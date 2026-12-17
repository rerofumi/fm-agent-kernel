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

  /// Safe named Jujutsu workspace identifier pattern (`[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}`) ([D-2004]).
  static final RegExp validWorkspaceNamePattern =
      JjWorkspaceOps.validWorkspaceNamePattern;

  /// Zone key used to detect nested repository lock acquisition ([D-2006]).
  static final Object _jjMutexZoneKey = Object();

  /// Non-interactive environment injected into every `jj` child process ([D-014]).
  static Map<String, String> buildNonInteractiveEnvironment() =>
      JjCliRunner.buildNonInteractiveEnvironment();

  /// Executes [action] on the driver's single FIFO [AsyncMutex].
  Future<T> runSerialized<T>(Future<T> Function() action) =>
      _withRepositoryLock(action);

  /// Executes [body] while holding the single shared repository [AsyncMutex] ([D-2006]).
  ///
  /// Throws [StateError] (`JJ_DRIVER_LOCK_REENTRY_FORBIDDEN`) immediately instead of
  /// deadlocking if a nested [JjDriver] method tries to acquire the same mutex inside
  /// a [runSerializedSession], [runAtomicOps], or [runSerialized] callback.
  Future<T> _withRepositoryLock<T>(Future<T> Function() body) async {
    if (identical(Zone.current[_jjMutexZoneKey], _mutex)) {
      throw StateError(
        'JJ_DRIVER_LOCK_REENTRY_FORBIDDEN: Nested JjDriver lock acquisition detected; use JjTransactionSession inside runSerializedSession/runAtomicOps.',
      );
    }
    return _mutex.synchronized(
      () => runZoned(
        body,
        zoneValues: <Object?, Object?>{_jjMutexZoneKey: _mutex},
      ),
    );
  }

  /// Acquires `_mutex` once and executes [action] with a lock-held [JjTransactionSession] ([D-2006]).
  Future<T> runSerializedSession<T>(
    Future<T> Function(JjTransactionSession tx) action,
  ) {
    return _withRepositoryLock(() {
      final tx = JjTransactionSession._(
        cliRunner: cliRunner,
        workspaceManager: _workspaceManager,
        workspaceHostRoot: workspaceHostRoot,
      );
      return action(tx);
    });
  }

  /// Acquires `_mutex` once, snapshots [repositoryPath], captures `preOpId`, and executes
  /// [action] inside `cliRunner.withOpRestoreRollback` ([D-2006]).
  ///
  /// If [action] throws or returns a result where `shouldRollback(result)` is `true`
  /// (default: `(r) => !r.ok`), automatically executes `jj op restore <preOpId>` and
  /// best-effort `jj workspace update-stale` on [refreshWorkspacesOnRollback] before
  /// releasing `_mutex`.
  Future<SyscallResult<T>> runAtomicOps<T>({
    String? repositoryPath,
    bool snapshotWorkingCopy = true,
    List<String> refreshWorkspacesOnRollback = const <String>[],
    bool Function(SyscallResult<T> result)? shouldRollback,
    required Future<SyscallResult<T>> Function(
      JjTransactionSession tx,
      String preOpId,
    ) action,
  }) {
    return _withRepositoryLock(() async {
      final tx = JjTransactionSession._(
        cliRunner: cliRunner,
        workspaceManager: _workspaceManager,
        workspaceHostRoot: workspaceHostRoot,
      );
      final preOpRes = await cliRunner.readCurrentOpId(
        ignoreWorkingCopy: !snapshotWorkingCopy,
        autoUpdateStale: snapshotWorkingCopy,
        repositoryPath: repositoryPath,
      );
      if (!preOpRes.ok) {
        return SyscallResult<T>.failure(preOpRes.error!);
      }
      final preOpId = preOpRes.value!.trim();
      if (preOpId.isEmpty) {
        return SyscallResult<T>.failure(
          const SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_EMPTY_OP_ID',
            message: 'Cannot snapshot pre-transaction op_id for atomic rollback.',
            recoverable: false,
          ),
        );
      }
      return cliRunner.withOpRestoreRollback<T>(
        preOpId: preOpId,
        repositoryPath: repositoryPath,
        shouldRollback: shouldRollback,
        afterRollback: () async {
          for (final rawWorkspaceRoot in refreshWorkspacesOnRollback) {
            final wsRoot = rawWorkspaceRoot.trim();
            if (wsRoot.isEmpty || !Directory(wsRoot).existsSync()) {
              continue;
            }
            await cliRunner.updateStale(repositoryPath: wsRoot);
          }
        },
        action: () => action(tx, preOpId),
      );
    });
  }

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
    return _withRepositoryLock(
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
    return _withRepositoryLock(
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
    return _withRepositoryLock(
      () => cliRunner.readCurrentCommitId(repositoryPath: repositoryPath),
    );
  }

  /// Non-destructively reads the current `@` `commit_id` for [pcb] ([D-308]).
  Future<String?> getCurrentCommitIdForPcb(ProcessControlBlock pcb) =>
      getCurrentCommitIdNonDestructive(repositoryPath: pcb.jjWorkspaceRoot);

  /// Non-destructively reads the current `jjChangeId` and `jjOpId` for Stage 8 audit logs ([D-010], [D-014]).
  Future<JjAuditInfo> getAuditInfo() =>
      _withRepositoryLock(_txManager.getAuditInfoLocked);

  /// Non-destructively reads process-specific `jjChangeId` and `jjOpId` for Stage 8 audit logs ([D-305]).
  Future<JjAuditInfo> getAuditInfoForProcess(ProcessControlBlock? pcb) {
    if (pcb == null || !pcb.hasIsolatedJjWorkspace) {
      return getAuditInfo();
    }
    return _withRepositoryLock(
      () => _txManager.getAuditInfoForIsolatedProcessLocked(pcb),
    );
  }

  /// Explicitly triggers a single-workspace working-copy snapshot for [pcb] inside the single [AsyncMutex] ([D-308], [D-1323]).
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopySnapshotForPcb(
    ProcessControlBlock pcb,
  ) {
    return _withRepositoryLock(
      () => _txManager.syncWorkingCopySnapshotForPcbLocked(pcb),
    );
  }

  /// Ensures an isolated transaction for [pcb] ([D-308], [D-905], [D-912]).
  Future<SyscallResult<JjTxContext>> ensureActiveTransactionForPcb(
    ProcessControlBlock pcb, {
    String? description,
  }) {
    if (pcb.hasIsolatedJjWorkspace) {
      return _withRepositoryLock(
        () => _txManager.ensureIsolatedPcbWorkspaceReadyLocked(pcb),
      );
    }
    return ensureActiveTransaction(description: description);
  }

  /// Safely runs `jj workspace update-stale` inside the single [AsyncMutex] ([D-905], [D-912]).
  Future<SyscallResult<String>> updateStaleWorkspace({
    String? repositoryPath,
  }) {
    return _withRepositoryLock(
      () => _workspaceManager.updateStaleWorkspaceLocked(
        repositoryPath: repositoryPath,
      ),
    );
  }

  /// Explicitly triggers a working-copy snapshot and updates [txContext] ([D-003], [D-014]).
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopySnapshot({
    String? repositoryPath,
  }) {
    return _withRepositoryLock(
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

    return _withRepositoryLock(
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
    final validation = JjTxManager.validateLogArgs(
      revset: revset,
      limit: limit,
      atOp: atOp,
    );
    if (!validation.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(validation.error!);
    }

    return _withRepositoryLock(
      () => _txManager.logLocked(
        trimmedRevset: validation.value!,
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
    final validation = JjTxManager.validateDiffArgs(
      rev: rev,
      paths: paths,
      atOp: atOp,
      namespace: namespaceOverride ?? namespace,
    );
    if (!validation.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(validation.error!);
    }
    final args = validation.value!;

    return _withRepositoryLock(
      () => _txManager.diffLocked(
        trimmedRev: args.trimmedRev,
        resolvedRelPaths: args.resolvedRelPaths,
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
    final res = await _withRepositoryLock(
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
    final res = await _withRepositoryLock(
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
    return _withRepositoryLock(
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
    final locked = await _withRepositoryLock(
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
      _withRepositoryLock(_workspaceManager.listWorkspacesLocked);

  /// Allocates an isolated `--no-colocate` `jj workspace` for a Stacked Changes task ([D-311]).
  Future<SyscallResult<AllocatedWorkspace>> allocateTaskWorkspace({
    required String taskId,
    String? baseChangeId,
    String? description,
  }) {
    return _withRepositoryLock(
      () => _workspaceManager.allocateTaskWorkspaceLocked(
        taskId: taskId,
        baseChangeId: baseChangeId,
        description: description,
        ensureActiveTransactionLocked: _txManager.ensureActiveTransactionLocked,
      ),
    );
  }

  /// Allocates an isolated `--no-colocate` named `jj workspace` at [workspaceRoot] ([D-2004]).
  Future<SyscallResult<AllocatedWorkspace>> allocateNamedWorkspace({
    required String workspaceName,
    required String workspaceRoot,
    String? baseChangeId,
    JjDefaultBaseStrategy defaultBaseStrategy =
        JjDefaultBaseStrategy.latestCommittedMainline,
    String? description,
    bool resolvePubOffline = false,
    String dartExecutable = 'dart',
    Map<String, String>? pubGetEnvironment,
  }) async {
    final nameErr = JjWorkspaceManager.validateNamedWorkspaceName(workspaceName);
    if (nameErr != null) {
      return SyscallResult<AllocatedWorkspace>.failure(nameErr);
    }
    final rootErr = JjWorkspaceManager.validateNamedWorkspaceRoot(
      workspaceRoot,
      workspaceHostRoot: workspaceHostRoot,
    );
    if (rootErr != null) {
      return SyscallResult<AllocatedWorkspace>.failure(rootErr);
    }

    final allocRes = await _withRepositoryLock(
      () => _workspaceManager.allocateNamedWorkspaceLocked(
        workspaceName: workspaceName,
        workspaceRoot: workspaceRoot,
        baseChangeId: baseChangeId,
        defaultBaseStrategy: defaultBaseStrategy,
        description: description,
        ensureActiveTransactionLocked: _txManager.ensureActiveTransactionLocked,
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
      await removeNamedWorkspace(
        workspaceName: ws.workspaceName,
        workspaceRoot: ws.workspaceRoot,
        workingChangeId: ws.workingChangeId,
        abandonChange: true,
      );
      return SyscallResult<AllocatedWorkspace>.failure(pubRes.error!);
    }
    return allocRes;
  }

  /// Re-attaches a missing/archived [workspaceRoot] directory onto [targetChangeId] ([D-2004]).
  Future<SyscallResult<AllocatedWorkspace>> reattachNamedWorkspace({
    required String workspaceName,
    required String workspaceRoot,
    required String targetChangeId,
  }) {
    final nameErr = JjWorkspaceManager.validateNamedWorkspaceName(workspaceName);
    if (nameErr != null) {
      return Future<SyscallResult<AllocatedWorkspace>>.value(
        SyscallResult<AllocatedWorkspace>.failure(nameErr),
      );
    }
    final rootErr = JjWorkspaceManager.validateNamedWorkspaceRoot(
      workspaceRoot,
      workspaceHostRoot: workspaceHostRoot,
    );
    if (rootErr != null) {
      return Future<SyscallResult<AllocatedWorkspace>>.value(
        SyscallResult<AllocatedWorkspace>.failure(rootErr),
      );
    }
    final validation = JjWorkspaceManager.validateReattachTargetRev(
      targetChangeId,
    );
    if (!validation.ok) {
      return Future<SyscallResult<AllocatedWorkspace>>.value(
        SyscallResult<AllocatedWorkspace>.failure(validation.error!),
      );
    }

    return _withRepositoryLock(
      () => _workspaceManager.reattachNamedWorkspaceLocked(
        workspaceName: workspaceName,
        workspaceRoot: workspaceRoot,
        trimmedRev: validation.value!,
      ),
    );
  }

  /// Forgets [workspaceName] and optionally abandons [workingChangeId] ([D-2004]).
  Future<({bool cleanedUp, String opId})> removeNamedWorkspace({
    required String workspaceName,
    required String workspaceRoot,
    String? workingChangeId,
    bool abandonChange = false,
  }) async {
    final opId = await _withRepositoryLock(
      () => _workspaceManager.removeNamedWorkspaceLocked(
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

  /// Non-destructively resolves the base `change_id` for new Kanban cards without advancing `@` ([D-905] §4.2).
  Future<SyscallResult<String>> resolveNonDestructiveBaseChangeId() =>
      _withRepositoryLock(
        _workspaceManager.resolveNonDestructiveBaseChangeIdLocked,
      );

  /// Non-destructively resolves the latest committed mainline base `change_id`,
  /// excluding uncommitted single-parent WIP `H` on `@` ([D-1804]).
  Future<SyscallResult<String>> resolveLatestCommittedMainlineBase() =>
      _withRepositoryLock(
        _workspaceManager.resolveLatestCommittedMainlineBaseLocked,
      );

  /// Integrates a completed card change `<W_c>` into mainline `@` under [runSerialized] ([D-1805], [D-1806]).
  Future<SyscallResult<MainlineMergeResult>> integrateCardIntoMainline({
    required String cardId,
    required String cardTitle,
    required String workingChangeId,
    String? cardWorkspaceRoot,
  }) =>
      _withRepositoryLock(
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
      _withRepositoryLock(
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
      _withRepositoryLock(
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
      _withRepositoryLock(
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

    final allocRes = await _withRepositoryLock(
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
    final validation = JjWorkspaceManager.validateReattachTargetRev(
      targetChangeId,
    );
    if (!validation.ok) {
      return Future<SyscallResult<AllocatedWorkspace>>.value(
        SyscallResult<AllocatedWorkspace>.failure(validation.error!),
      );
    }

    return _withRepositoryLock(
      () => _workspaceManager.reattachCardWorkspaceLocked(
        workspaceName: workspaceName,
        workspaceRoot: workspaceRoot,
        trimmedRev: validation.value!,
      ),
    );
  }

  /// Rebases [sourceRev] (and its descendants) onto [destinationRev] ([D-905] §4.2).
  Future<SyscallResult<String>> rebaseRevision({
    required String sourceRev,
    required String destinationRev,
    String? workspaceRoot,
  }) {
    final validation = JjStackedMergeOps.validateRebaseRevisionArgs(
      sourceRev: sourceRev,
      destinationRev: destinationRev,
    );
    if (!validation.ok) {
      return Future<SyscallResult<String>>.value(
        SyscallResult<String>.failure(validation.error!),
      );
    }
    final args = validation.value!;

    return _withRepositoryLock(
      () => _stackedOps.rebaseRevisionLocked(
        sourceRev: args.sourceRev,
        destinationRev: args.destinationRev,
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
    final opId = await _withRepositoryLock(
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
    return _withRepositoryLock(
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
    final err = JjStackedMergeOps.validateIntegrateWorkerChangeIds(
      workerChangeIds,
    );
    if (err != null) {
      return Future<
          SyscallResult<
              ({
                StackedCascadeTaskResult task,
                List<StackedCascadeTaskResult> cascaded,
                String opId,
              })>>.value(
        SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(err),
      );
    }

    return _withRepositoryLock(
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
    return _withRepositoryLock(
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

    return _withRepositoryLock(() async {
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

  /// Non-destructively inspects [target]'s current `commitId`, `hasConflicts`,
  /// and `/workspace/...`-normalized `conflictedFiles` under `_mutex` ([D-2005]).
  Future<SyscallResult<JjWorkspaceRevisionStatus>> inspectWorkspaceRevision({
    required JjWorkspaceTarget target,
  }) {
    return _withRepositoryLock(
      () => _stackedOps.inspectWorkspaceRevisionLocked(target: target),
    );
  }

  /// Snapshots [primary.workspaceRoot] (unless [alreadySnapshottedOpId] is supplied)
  /// and cascades `jj workspace update-stale` + conflict inspection across [descendants]
  /// in caller-supplied topological order under `_mutex` ([D-2005]).
  Future<
      SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>> syncWorkspaceAndCascade({
    required JjWorkspaceTarget primary,
    required List<JjWorkspaceTarget> descendants,
    String? alreadySnapshottedOpId,
  }) {
    return _withRepositoryLock(
      () => _stackedOps.syncWorkspaceAndCascadeLocked(
        primary: primary,
        descendants: descendants,
        alreadySnapshottedOpId: alreadySnapshottedOpId,
      ),
    );
  }

  /// Integrates one or more [sourceChangeIds] into [target.workingChangeId], optionally
  /// abandons [sourceChangeIds], runs `update-stale` on [target.workspaceRoot],
  /// and cascades `update-stale` across [descendants] under `_mutex` ([D-2005]).
  Future<
      SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>> integrateChangesIntoWorkspaceAndCascade({
    required JjWorkspaceTarget target,
    required List<String> sourceChangeIds,
    bool abandonSourceChanges = true,
    List<JjWorkspaceTarget> descendants = const <JjWorkspaceTarget>[],
  }) {
    final validationErr =
        JjStackedMergeOps.validateIntegrateWorkerChangeIds(sourceChangeIds);
    if (validationErr != null) {
      return Future<
          SyscallResult<
              ({
                JjWorkspaceRevisionStatus primary,
                List<JjWorkspaceRevisionStatus> cascaded,
                String opId,
              })>>.value(
        SyscallResult<
            ({
              JjWorkspaceRevisionStatus primary,
              List<JjWorkspaceRevisionStatus> cascaded,
              String opId,
            })>.failure(validationErr),
      );
    }
    return _withRepositoryLock(
      () => _stackedOps.integrateChangesIntoWorkspaceAndCascadeLocked(
        target: target,
        sourceChangeIds: sourceChangeIds,
        abandonSourceChanges: abandonSourceChanges,
        descendants: descendants,
      ),
    );
  }

  /// Reads Git-format unified diff for [workspaceRoot] (`rev: '@'`) when present on disk,
  /// falling back under `_mutex` to `change_id(<workingChangeId>) ~ root()` and then `<commitId>`
  /// in [workspaceHostRoot] ([D-2005]).
  Future<SyscallResult<String>> diffTargetWithFallback({
    String? workspaceRoot,
    String? workingChangeId,
    String? commitId,
  }) async {
    final wsRoot = (workspaceRoot ?? '').trim();
    if (wsRoot.isNotEmpty && Directory(wsRoot).existsSync()) {
      final res = await diff(
        rev: '@',
        forceIgnoreWorkingCopy: true,
        repositoryPath: wsRoot,
      );
      if (!res.ok) {
        return SyscallResult<String>.failure(res.error!);
      }
      return SyscallResult<String>.success((res.value!['diff'] as String?) ?? '');
    }

    return _withRepositoryLock(() async {
      final changeId = (workingChangeId ?? '').trim();
      if (JjCliRunner.validJjChangeIdPattern.hasMatch(changeId)) {
        final revset = 'change_id($changeId) ~ root()';
        final checkRes = await cliRunner.logJson(revset: revset, limit: 1);
        if (checkRes.ok && checkRes.value!.isNotEmpty) {
          final diffRes = await _txManager.diffLocked(
            trimmedRev: revset,
            resolvedRelPaths: const <String>[],
            forceIgnoreWorkingCopy: true,
            repositoryPath: workspaceHostRoot,
          );
          if (diffRes.ok) {
            return SyscallResult<String>.success(
              (diffRes.value!['diff'] as String?) ?? '',
            );
          }
        }
      }

      final commit = (commitId ?? '').trim();
      if (commit.isNotEmpty && !commit.startsWith('-')) {
        final diffRes = await _txManager.diffLocked(
          trimmedRev: commit,
          resolvedRelPaths: const <String>[],
          forceIgnoreWorkingCopy: true,
          repositoryPath: workspaceHostRoot,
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
              'Target has neither an existing workspaceRoot nor a valid workingChangeId/commitId.',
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
    final err = JjTxManager.validateTxDescribeArgs(message);
    if (err != null) {
      return SyscallResult<Map<String, dynamic>>.failure(err);
    }

    return _withRepositoryLock(() => _txManager.txDescribeLocked(message: message));
  }

  /// Non-destructively inspects First-Class Conflicts on [rev] (`sys_jj_conflicts`) ([D-310]).
  @override
  Future<SyscallResult<Map<String, dynamic>>> inspectConflictsNonDestructive({
    String rev = '@',
    VfsNamespace? namespaceOverride,
    String? repositoryPath,
  }) {
    final validation = JjStackedMergeOps.validateInspectConflictsRev(rev);
    if (!validation.ok) {
      return Future<SyscallResult<Map<String, dynamic>>>.value(
        SyscallResult<Map<String, dynamic>>.failure(validation.error!),
      );
    }
    return _withRepositoryLock(
      () => _stackedOps.inspectConflictsNonDestructiveLocked(
        rev: validation.value!,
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

    return _withRepositoryLock(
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
    return _withRepositoryLock(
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
    return _withRepositoryLock(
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

    return _withRepositoryLock(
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

    return _withRepositoryLock(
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

/// Lock-held low-level Jujutsu execution session ([D-2006]).
///
/// Constructed exclusively by [JjDriver.runSerializedSession] and [JjDriver.runAtomicOps]
/// while `JjDriver._mutex` is held. Does NOT expose [JjDriver], preventing accidental
/// recursive lock acquisition deadlocks.
final class JjTransactionSession {
  const JjTransactionSession._({
    required this.cliRunner,
    required this.workspaceManager,
    required this.workspaceHostRoot,
  });

  /// Lock-free `jj` CLI runner (`run`, `runWithAutoUpdateStale`, `logJson`, `logLines`,
  /// `readCurrentOpId`, `readCurrentCommitId`, `readShortChangeId`, `resolveSingleShortChangeId`,
  /// `readConflictedFiles`, `readTextFileAtRevIgnoreWc`, `diffStat`, `diffSummary`,
  /// `newWorkingCopy`, `commitPaths`, `squashPaths`, `rebase`, `abandon`,
  /// `updateStale`, `workspaceForget`, `opRestore`, `withOpRestoreRollback`).
  final JjCliRunner cliRunner;

  /// Lock-free workspace manager (`resolveLatestCommittedMainlineBaseLocked`,
  /// `resolveNonDestructiveBaseChangeIdLocked`, `updateStaleWorkspaceLocked`, etc.).
  final JjWorkspaceManager workspaceManager;

  final String workspaceHostRoot;
}
