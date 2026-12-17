import 'dart:io';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';

import '../audit/file_audit_log_sink.dart';
import 'jj_cli_runner.dart';
import 'jj_workspace_ops.dart';

/// Lock-free Jujutsu stacked changes, multi-parent merge, conflict inspection, and integration operations ([D-309], [D-310], [D-311], [D-1307]).
///
/// All methods ending in `Locked` MUST be invoked while the caller holds
/// Level 2 (`JjDriver._mutex`). Internally they execute exclusively via
/// [cliRunner] so the non-reentrant mutex is never re-acquired.
class JjStackedMergeOps {
  const JjStackedMergeOps({
    required this.cliRunner,
    required this.txContext,
    required this.workspaceHostRoot,
  });

  final JjCliRunner cliRunner;
  final JjTxContext txContext;
  final String workspaceHostRoot;

  /// Validates [rev] before `inspectConflictsNonDestructive` ([D-1910]).
  static SyscallResult<String> validateInspectConflictsRev(String rev) {
    final trimmedRev = rev.trim();
    if (trimmedRev.isEmpty || trimmedRev.startsWith('-')) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message:
              'Argument "rev" must be a non-empty revision expression not starting with "-".',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<String>.success(trimmedRev);
  }

  /// Validates [sourceRev] and [destinationRev] before `rebaseRevision` ([D-1910]).
  static SyscallResult<({String sourceRev, String destinationRev})>
      validateRebaseRevisionArgs({
    required String sourceRev,
    required String destinationRev,
  }) {
    final trimmedSrc = sourceRev.trim();
    final trimmedDst = destinationRev.trim();
    if (trimmedSrc.isEmpty ||
        trimmedSrc.startsWith('-') ||
        trimmedDst.isEmpty ||
        trimmedDst.startsWith('-')) {
      return const SyscallResult<
          ({String sourceRev, String destinationRev})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message:
              'sourceRev and destinationRev must be non-empty non-flag revisions.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<({String sourceRev, String destinationRev})>.success(
      (sourceRev: trimmedSrc, destinationRev: trimmedDst),
    );
  }

  /// Validates [workerChangeIds] before `integrateWorkerChangesIntoTask` ([D-1910]).
  static SyscallError? validateIntegrateWorkerChangeIds(
    List<String> workerChangeIds,
  ) {
    if (workerChangeIds.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGS',
        message: 'workerChangeIds must contain at least one Change ID.',
        recoverable: true,
      );
    }
    for (final id in workerChangeIds) {
      final trimmed = id.trim();
      if (trimmed.isEmpty || trimmed.startsWith('-')) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message:
              'Each entry in workerChangeIds must be a non-empty non-flag revision string.',
          recoverable: true,
        );
      }
    }
    return null;
  }

  /// Non-destructively inspects First-Class Conflicts on [rev] (`sys_jj_conflicts`) ([D-310], [D-1910]).
  Future<SyscallResult<Map<String, dynamic>>>
      inspectConflictsNonDestructiveLocked({
    String rev = '@',
    VfsNamespace? namespaceOverride,
    String? repositoryPath,
  }) async {
    final opRes = await cliRunner.readCurrentOpId(
      repositoryPath: repositoryPath,
    );
    final opId = opRes.ok ? opRes.value! : '';

    final conflictRes = await cliRunner.readConflictedFiles(
      rev: rev,
      ignoreWorkingCopy: true,
      autoUpdateStale: true,
      repositoryPath: repositoryPath,
      projectToNamespace: namespaceOverride,
    );
    if (!conflictRes.ok) {
      final err = conflictRes.error!;
      if (err.reason == 'AMBIGUOUS_REVISION' ||
          err.reason == 'JJ_JSON_PARSE_ERROR' ||
          err.reason == 'JJ_TARGET_NOT_FOUND') {
        return SyscallResult<Map<String, dynamic>>.failure(err);
      }
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_TARGET_NOT_FOUND',
          message:
              'Revision "$rev" could not be resolved for conflict inspection: ${err.message}',
          recoverable: true,
        ),
      );
    }

    final info = conflictRes.value!;
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'rev': rev,
      'changeId': info.changeId,
      'commitId': info.commitId,
      'hasConflicts': info.hasConflicts,
      'files': info.conflictedFiles,
      'opId': ?(opId.isNotEmpty ? opId : null),
    });
  }

  /// Creates a multi-parent merge commit over [changeIds] (`sys_jj_merge`) ([D-309]).
  Future<SyscallResult<Map<String, dynamic>>> mergeChangesLocked({
    required List<String> changeIds,
    String? message,
    VfsNamespace? namespaceOverride,
    required Future<SyscallResult<({JjTxContext context, bool alreadyActive})>>
            Function({String? description})
        ensureActiveTransactionLocked,
  }) async {
    ensureAgentOsGitignoreSync(workspaceHostRoot);

    if (txContext.state == TxState.readOnly) {
      final txRes = await ensureActiveTransactionLocked(
        description: 'agent-os: working change',
      );
      if (!txRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(txRes.error!);
      }
    }
    txContext.anchorWorkingChangeId ??= txContext.workingChangeId;

    final resolvedParents = <String>[];
    final seenParents = <String>{};
    for (final rawId in changeIds) {
      final resolvedRes = await cliRunner.resolveSingleShortChangeId(
        rev: rawId,
      );
      if (!resolvedRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(resolvedRes.error!);
      }
      final resolved = resolvedRes.value!;
      if (seenParents.add(resolved)) {
        resolvedParents.add(resolved);
      }
    }

    if (resolvedParents.length < 2) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MERGE_PARENTS',
          message:
              'sys_jj_merge requires at least 2 distinct parent Change IDs.',
          recoverable: true,
        ),
      );
    }

    final effectiveMessage = (message != null && message.trim().isNotEmpty)
        ? message.trim()
        : 'agent-os: merge worker changes';
    final newRes = await cliRunner.newWorkingCopy(
      parents: resolvedParents,
      message: effectiveMessage,
      autoUpdateStale: true,
    );
    if (!newRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(newRes.error!);
    }

    final conflictRes = await inspectConflictsNonDestructiveLocked(
      rev: '@',
      namespaceOverride: namespaceOverride,
    );
    if (!conflictRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(conflictRes.error!);
    }
    final info = conflictRes.value!;
    final mergeChangeId = info['changeId'] as String;
    final mergeCommitId = info['commitId'] as String;
    final hasConflicts = info['hasConflicts'] == true;
    final files = (info['files'] as List<dynamic>).cast<String>();
    final opId = (info['opId'] as String?) ?? txContext.currentOpId ?? '';

    txContext.updateSnapshot(
      currentOpId: opId,
      workingChangeId: mergeChangeId,
    );
    txContext.pendingWorkerChangeIds.addAll(resolvedParents);

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'mergeChangeId': mergeChangeId,
      'mergeCommitId': mergeCommitId,
      'parentChangeIds': resolvedParents,
      'anchorWorkingChangeId': txContext.anchorWorkingChangeId,
      'hasConflicts': hasConflicts,
      'conflictedFiles': files,
      'jjOpId': opId,
    });
  }

  /// Flattens a resolved merge (or worker) change onto the single-parent anchor
  /// working change `W_lead` (`sys_jj_integrate`) ([D-309]).
  Future<SyscallResult<Map<String, dynamic>>> integrateIntoWorkingChangeLocked({
    String sourceRev = '@',
    List<String>? abandonChangeIds,
    Set<String> protectedChangeIds = const <String>{},
    VfsNamespace? namespaceOverride,
  }) async {
    if (txContext.state != TxState.active) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'NO_ACTIVE_TRANSACTION',
          message:
              'Cannot integrate: no active isolated transaction (TxState != active).',
          recoverable: true,
        ),
      );
    }

    ensureAgentOsGitignoreSync(workspaceHostRoot);

    // Finalize main working copy snapshot prior to conflict check.
    final snapRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
    );
    if (!snapRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(snapRes.error!);
    }

    final conflictRes = await inspectConflictsNonDestructiveLocked(
      rev: sourceRev,
      namespaceOverride: namespaceOverride,
    );
    if (!conflictRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(conflictRes.error!);
    }
    final info = conflictRes.value!;
    final sourceChangeId = info['changeId'] as String;
    final hasConflicts = info['hasConflicts'] == true;
    final files = (info['files'] as List<dynamic>).cast<String>();
    if (hasConflicts) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'UNRESOLVED_CONFLICTS',
          message:
              'Cannot integrate "$sourceRev": unresolved First-Class Conflicts remain.',
          recoverable: true,
          hint:
              'Inspect conflicted files via sys_jj_conflicts / sys_read_lines, resolve all conflict markers with sys_edit_block or a conflict_resolver worker, verify tests, then retry.',
          details: <String, dynamic>{
            'conflictedFiles': files,
            'workingChangeId': sourceChangeId,
          },
        ),
      );
    }

    final anchorId = txContext.anchorWorkingChangeId ?? txContext.workingChangeId;
    if (anchorId == null || anchorId.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'NO_ANCHOR_WORKING_CHANGE',
          message: 'No single-parent anchor working change is recorded.',
          recoverable: false,
        ),
      );
    }

    if (sourceChangeId != anchorId) {
      final restoreRes = await cliRunner.run(<String>[
        'restore',
        '--from',
        sourceChangeId,
        '--into',
        anchorId,
      ]);
      if (!restoreRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(restoreRes.error!);
      }

      final editRes = await cliRunner.run(<String>['edit', anchorId]);
      if (!editRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(editRes.error!);
      }
    }

    final candidateAbandon = <String>[
      ...(abandonChangeIds ?? txContext.pendingWorkerChangeIds),
      if (sourceChangeId != anchorId) sourceChangeId,
    ];
    final toAbandon = <String>[];
    final seenAbandon = <String>{};
    for (final raw in candidateAbandon) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty || trimmed.startsWith('-')) {
        continue;
      }
      final resolved = await cliRunner.readShortChangeId(rev: trimmed);
      if (resolved == null ||
          resolved.isEmpty ||
          resolved == anchorId ||
          resolved == txContext.parentChangeId ||
          protectedChangeIds.contains(resolved)) {
        continue;
      }
      if (seenAbandon.add(resolved)) {
        toAbandon.add(resolved);
      }
    }

    if (toAbandon.isNotEmpty) {
      final abandonRes = await cliRunner.abandon(toAbandon);
      if (!abandonRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(abandonRes.error!);
      }
    }

    final opRes = await cliRunner.readCurrentOpId();
    if (!opRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(opRes.error!);
    }
    final newOpId = opRes.value!;

    txContext.anchorWorkingChangeId = anchorId;
    txContext.pendingWorkerChangeIds.clear();
    txContext.updateSnapshot(
      currentOpId: newOpId,
      workingChangeId: anchorId,
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'integratedChangeId': anchorId,
      'abandonedChangeIds': toAbandon,
      'jjOpId': newOpId,
    });
  }

  /// Rebases [sourceRev] (and its descendants) onto [destinationRev] and optionally
  /// refreshes [workspaceRoot] with `jj workspace update-stale` ([D-905] §4.2).
  Future<SyscallResult<String>> rebaseRevisionLocked({
    required String sourceRev,
    required String destinationRev,
    String? workspaceRoot,
  }) async {
    final rebaseRes = await cliRunner.rebase(
      sourceRev: sourceRev,
      destinationRev: destinationRev,
    );
    if (!rebaseRes.ok) {
      return SyscallResult<String>.failure(rebaseRes.error!);
    }

    if (workspaceRoot != null &&
        workspaceRoot.trim().isNotEmpty &&
        Directory(workspaceRoot).existsSync()) {
      final updateRes = await cliRunner.updateStale(
        repositoryPath: workspaceRoot,
      );
      if (!updateRes.ok) {
        return SyscallResult<String>.failure(updateRes.error!);
      }
    }

    final opRes = await cliRunner.readCurrentOpId();
    return SyscallResult<String>.success(opRes.ok ? opRes.value! : '');
  }

  /// Snapshots [taskNode]'s workspace and cascades `workspace update-stale` in topological order,
  /// returning immutable [StackedCascadeTaskResult] snapshots without mutating inputs ([D-311], [D-1323]).
  Future<
      SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>> syncTaskNodeAndCascadeLocked({
    required StackedTaskNode taskNode,
    required List<StackedTaskNode> descendants,
    String? alreadySnapshottedOpId,
  }) async {
    var opId = alreadySnapshottedOpId ?? '';
    if (alreadySnapshottedOpId == null) {
      final snapRes = await cliRunner.readCurrentOpId(
        ignoreWorkingCopy: false,
        autoUpdateStale: true,
        repositoryPath: taskNode.workspaceRoot,
      );
      if (!snapRes.ok) {
        return SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(
          snapRes.error!,
        );
      }
      opId = snapRes.value!;
    }

    final selfRes = await inspectTaskNodeMetadataLocked(taskNode);
    if (!selfRes.ok) {
      return SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>.failure(
        selfRes.error!,
      );
    }

    final cascadeRes = await cascadeUpdateStaleLocked(
      descendants: descendants,
      initialOpId: opId,
    );
    if (!cascadeRes.ok) {
      return SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>.failure(
        cascadeRes.error!,
      );
    }

    return SyscallResult<
        ({
          StackedCascadeTaskResult task,
          List<StackedCascadeTaskResult> cascaded,
          String opId,
        })>.success(
      (
        task: selfRes.value!,
        cascaded: cascadeRes.value!.cascaded,
        opId: cascadeRes.value!.opId,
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
          })>> integrateWorkerChangesIntoTaskLocked({
    required StackedTaskNode taskNode,
    required List<String> workerChangeIds,
    bool abandonWorkerChanges = true,
    List<StackedTaskNode> descendants = const <StackedTaskNode>[],
  }) async {
    // 1. Validate worker Change IDs exist.
    final resolvedWorkers = <String>[];
    final seen = <String>{};
    for (final raw in workerChangeIds) {
      final resolvedRes = await cliRunner.resolveSingleShortChangeId(rev: raw);
      if (!resolvedRes.ok) {
        return SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(resolvedRes.error!);
      }
      final resolved = resolvedRes.value!;
      if (resolved != taskNode.workingChangeId && seen.add(resolved)) {
        resolvedWorkers.add(resolved);
      }
    }

    // 2. Snapshot task workspace first so any prior local edits are committed.
    final snapRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
      repositoryPath: taskNode.workspaceRoot,
    );
    if (!snapRes.ok) {
      return SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>.failure(
        snapRes.error!,
      );
    }

    if (resolvedWorkers.isNotEmpty) {
      // Record main @ change_id so we can restore main working copy if needed.
      final prevMainChangeId = (await cliRunner.readShortChangeId()) ?? '';

      // Create temporary merge change combining taskNode.workingChangeId + worker changes.
      final newRes = await cliRunner.newWorkingCopy(
        parents: <String>[taskNode.workingChangeId, ...resolvedWorkers],
        message: 'agent-os: integrate workers into ${taskNode.taskId}',
      );
      if (!newRes.ok) {
        return SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(
          newRes.error!,
        );
      }

      final mergeIdRes = await cliRunner.run(<String>[
        'log',
        '--no-graph',
        '-r',
        '@',
        '--ignore-working-copy',
        '-T',
        'change_id.short(12)',
      ]);
      if (!mergeIdRes.ok) {
        return SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(
          mergeIdRes.error!,
        );
      }
      final mergeChangeId = (mergeIdRes.value!.stdout as String).trim();

      // Transfer merged tree (including any First-Class Conflicts) into taskNode.workingChangeId.
      final restoreRes = await cliRunner.run(<String>[
        'restore',
        '--from',
        mergeChangeId,
        '--into',
        taskNode.workingChangeId,
      ]);
      if (!restoreRes.ok) {
        return SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(
          restoreRes.error!,
        );
      }

      if (prevMainChangeId.isNotEmpty && prevMainChangeId != mergeChangeId) {
        await cliRunner.run(<String>['edit', prevMainChangeId]);
      }

      final toAbandon = <String>[
        if (mergeChangeId.isNotEmpty &&
            mergeChangeId != taskNode.workingChangeId)
          mergeChangeId,
        if (abandonWorkerChanges)
          ...resolvedWorkers.where(
            (id) =>
                id != taskNode.workingChangeId &&
                id != prevMainChangeId &&
                id != txContext.parentChangeId &&
                id != txContext.anchorWorkingChangeId,
          ),
      ];
      if (toAbandon.isNotEmpty) {
        await cliRunner.abandon(toAbandon);
      }

      // Update task workspace working copy to match updated c_A.
      final updateTaskWsRes = await cliRunner.updateStale(
        repositoryPath: taskNode.workspaceRoot,
      );
      if (!updateTaskWsRes.ok &&
          !JjWorkspaceOps.isStaleWorkingCopyError(
            updateTaskWsRes.error!.message,
          )) {
        return SyscallResult<
            ({
              StackedCascadeTaskResult task,
              List<StackedCascadeTaskResult> cascaded,
              String opId,
            })>.failure(
          updateTaskWsRes.error!,
        );
      }
    }

    final opRes = await cliRunner.readCurrentOpId();
    final opId = opRes.ok ? opRes.value! : '';

    final selfRes = await inspectTaskNodeMetadataLocked(taskNode);
    if (!selfRes.ok) {
      return SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>.failure(
        selfRes.error!,
      );
    }

    final cascadeRes = await cascadeUpdateStaleLocked(
      descendants: descendants,
      initialOpId: opId,
    );
    if (!cascadeRes.ok) {
      return SyscallResult<
          ({
            StackedCascadeTaskResult task,
            List<StackedCascadeTaskResult> cascaded,
            String opId,
          })>.failure(
        cascadeRes.error!,
      );
    }

    return SyscallResult<
        ({
          StackedCascadeTaskResult task,
          List<StackedCascadeTaskResult> cascaded,
          String opId,
        })>.success(
      (
        task: selfRes.value!,
        cascaded: cascadeRes.value!.cascaded,
        opId: cascadeRes.value!.opId,
      ),
    );
  }

  /// Non-destructively inspects [node]'s `commitId`, `hasConflicts`, `conflictedFiles`,
  /// and derived `state` without mutating [node] ([D-311], [D-1323]).
  Future<SyscallResult<StackedCascadeTaskResult>> inspectTaskNodeMetadataLocked(
    StackedTaskNode node,
  ) async {
    final conflictRes = await inspectConflictsNonDestructiveLocked(
      rev: node.workingChangeId,
      namespaceOverride: VfsNamespace(workspaceHostRoot: node.workspaceRoot),
    );
    if (!conflictRes.ok) {
      return SyscallResult<StackedCascadeTaskResult>.failure(
        conflictRes.error!,
      );
    }
    final info = conflictRes.value!;
    final commitId = (info['commitId'] as String?)?.trim() ?? '';
    final hasConflicts = info['hasConflicts'] == true;
    final files = (info['files'] as List<dynamic>).cast<String>();

    final nextState = hasConflicts
        ? StackedTaskState.conflict
        : (node.state == StackedTaskState.conflict
            ? StackedTaskState.todo
            : node.state);

    return SyscallResult<StackedCascadeTaskResult>.success(
      StackedCascadeTaskResult(
        taskId: node.taskId,
        workingChangeId: node.workingChangeId,
        commitId: commitId.isNotEmpty ? commitId : node.commitId,
        hasConflicts: hasConflicts,
        conflictedFiles: files,
        state: nextState.wireValue,
      ),
    );
  }

  /// Cascades `jj workspace update-stale` and conflict inspection to [descendants]
  /// without mutating input nodes ([D-311], [D-1323]).
  Future<SyscallResult<({List<StackedCascadeTaskResult> cascaded, String opId})>>
      cascadeUpdateStaleLocked({
    required List<StackedTaskNode> descendants,
    required String initialOpId,
  }) async {
    final cascaded = <StackedCascadeTaskResult>[];
    var latestOpId = initialOpId;

    for (final childNode in descendants) {
      if (Directory(childNode.workspaceRoot).existsSync()) {
        final updateRes = await cliRunner.updateStale(
          repositoryPath: childNode.workspaceRoot,
        );
        if (!updateRes.ok) {
          return SyscallResult<
              ({List<StackedCascadeTaskResult> cascaded, String opId})>.failure(
            updateRes.error!,
          );
        }
      }

      final opRes = await cliRunner.readCurrentOpId();
      if (opRes.ok && opRes.value!.isNotEmpty) {
        latestOpId = opRes.value!;
      }

      final metaRes = await inspectTaskNodeMetadataLocked(childNode);
      if (!metaRes.ok) {
        return SyscallResult<
            ({List<StackedCascadeTaskResult> cascaded, String opId})>.failure(
          metaRes.error!,
        );
      }

      cascaded.add(metaRes.value!);
    }

    return SyscallResult<
        ({List<StackedCascadeTaskResult> cascaded, String opId})>.success(
      (
        cascaded: List<StackedCascadeTaskResult>.unmodifiable(cascaded),
        opId: latestOpId,
      ),
    );
  }

  /// Non-destructively inspects [target]'s current `commitId`, `hasConflicts`,
  /// and `/workspace/...`-normalized `conflictedFiles` without mutating [target] ([D-2005]).
  Future<SyscallResult<JjWorkspaceRevisionStatus>> inspectWorkspaceRevisionLocked({
    required JjWorkspaceTarget target,
  }) async {
    final wsRoot = target.workspaceRoot.trim();
    final useWorkspace = wsRoot.isNotEmpty && Directory(wsRoot).existsSync();
    final workingChangeId = target.workingChangeId.trim();
    final commitId = target.commitId.trim();
    final rev = workingChangeId.isNotEmpty
        ? workingChangeId
        : (commitId.isNotEmpty ? commitId : '@');
    final conflictRes = await cliRunner.readConflictedFiles(
      rev: rev,
      ignoreWorkingCopy: true,
      autoUpdateStale: true,
      repositoryPath: useWorkspace ? wsRoot : null,
      projectToNamespace: VfsNamespace(
        workspaceHostRoot: useWorkspace ? wsRoot : workspaceHostRoot,
      ),
    );
    if (!conflictRes.ok) {
      return SyscallResult<JjWorkspaceRevisionStatus>.failure(
        conflictRes.error!,
      );
    }
    final info = conflictRes.value!;
    return SyscallResult<JjWorkspaceRevisionStatus>.success(
      JjWorkspaceRevisionStatus(
        id: target.id,
        workingChangeId:
            info.changeId.isNotEmpty ? info.changeId : target.workingChangeId,
        commitId: info.commitId.isNotEmpty ? info.commitId : target.commitId,
        hasConflicts: info.hasConflicts,
        conflictedFiles: info.conflictedFiles,
      ),
    );
  }

  /// Cascades `jj workspace update-stale` and conflict inspection across [descendants]
  /// in caller-supplied topological order ([D-2005]).
  Future<
      SyscallResult<
          ({
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>> cascadeUpdateStaleForTargetsLocked({
    required List<JjWorkspaceTarget> descendants,
    required String initialOpId,
  }) async {
    final cascaded = <JjWorkspaceRevisionStatus>[];
    var latestOpId = initialOpId;

    for (final child in descendants) {
      final wsRoot = child.workspaceRoot.trim();
      if (wsRoot.isNotEmpty && Directory(wsRoot).existsSync()) {
        final updateRes = await cliRunner.updateStale(repositoryPath: wsRoot);
        if (!updateRes.ok) {
          return SyscallResult<
              ({
                List<JjWorkspaceRevisionStatus> cascaded,
                String opId,
              })>.failure(updateRes.error!);
        }
      }

      final opRes = await cliRunner.readCurrentOpId();
      if (opRes.ok && opRes.value!.isNotEmpty) {
        latestOpId = opRes.value!;
      }

      final statusRes = await inspectWorkspaceRevisionLocked(target: child);
      if (!statusRes.ok) {
        return SyscallResult<
            ({
              List<JjWorkspaceRevisionStatus> cascaded,
              String opId,
            })>.failure(statusRes.error!);
      }
      cascaded.add(statusRes.value!);
    }

    return SyscallResult<
        ({
          List<JjWorkspaceRevisionStatus> cascaded,
          String opId,
        })>.success(
      (
        cascaded: List<JjWorkspaceRevisionStatus>.unmodifiable(cascaded),
        opId: latestOpId,
      ),
    );
  }

  /// Snapshots [primary.workspaceRoot] (unless [alreadySnapshottedOpId] is supplied)
  /// and cascades `jj workspace update-stale` + conflict inspection across [descendants] ([D-2005]).
  Future<
      SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>> syncWorkspaceAndCascadeLocked({
    required JjWorkspaceTarget primary,
    required List<JjWorkspaceTarget> descendants,
    String? alreadySnapshottedOpId,
  }) async {
    var opId = alreadySnapshottedOpId ?? '';
    if (alreadySnapshottedOpId == null) {
      final wsRoot = primary.workspaceRoot.trim();
      final snapRes = await cliRunner.readCurrentOpId(
        ignoreWorkingCopy: false,
        autoUpdateStale: true,
        repositoryPath: wsRoot.isNotEmpty ? wsRoot : null,
      );
      if (!snapRes.ok) {
        return SyscallResult<
            ({
              JjWorkspaceRevisionStatus primary,
              List<JjWorkspaceRevisionStatus> cascaded,
              String opId,
            })>.failure(snapRes.error!);
      }
      opId = snapRes.value!;
    }

    final selfRes = await inspectWorkspaceRevisionLocked(target: primary);
    if (!selfRes.ok) {
      return SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>.failure(selfRes.error!);
    }

    final cascadeRes = await cascadeUpdateStaleForTargetsLocked(
      descendants: descendants,
      initialOpId: opId,
    );
    if (!cascadeRes.ok) {
      return SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>.failure(cascadeRes.error!);
    }

    return SyscallResult<
        ({
          JjWorkspaceRevisionStatus primary,
          List<JjWorkspaceRevisionStatus> cascaded,
          String opId,
        })>.success(
      (
        primary: selfRes.value!,
        cascaded: cascadeRes.value!.cascaded,
        opId: cascadeRes.value!.opId,
      ),
    );
  }

  /// Integrates one or more [sourceChangeIds] into [target.workingChangeId] via a
  /// temporary multi-parent merge + `jj restore --from ... --into ...`, optionally
  /// abandons [sourceChangeIds], runs `update-stale` on [target.workspaceRoot], and
  /// cascades `update-stale` across [descendants] ([D-2005]).
  Future<
      SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>> integrateChangesIntoWorkspaceAndCascadeLocked({
    required JjWorkspaceTarget target,
    required List<String> sourceChangeIds,
    bool abandonSourceChanges = true,
    List<JjWorkspaceTarget> descendants = const <JjWorkspaceTarget>[],
  }) async {
    final validationErr =
        JjStackedMergeOps.validateIntegrateWorkerChangeIds(sourceChangeIds);
    if (validationErr != null) {
      return SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>.failure(validationErr);
    }

    // 1. Validate source Change IDs exist and dedupe against the target change.
    final resolvedSources = <String>[];
    final seen = <String>{};
    for (final raw in sourceChangeIds) {
      final resolvedRes = await cliRunner.resolveSingleShortChangeId(rev: raw);
      if (!resolvedRes.ok) {
        return SyscallResult<
            ({
              JjWorkspaceRevisionStatus primary,
              List<JjWorkspaceRevisionStatus> cascaded,
              String opId,
            })>.failure(resolvedRes.error!);
      }
      final resolved = resolvedRes.value!;
      if (resolved != target.workingChangeId && seen.add(resolved)) {
        resolvedSources.add(resolved);
      }
    }

    // 2. Snapshot target workspace so prior local edits are committed.
    final targetWsRoot = target.workspaceRoot.trim();
    final targetWsExists =
        targetWsRoot.isNotEmpty && Directory(targetWsRoot).existsSync();
    final snapRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
      repositoryPath: targetWsExists ? targetWsRoot : null,
    );
    if (!snapRes.ok) {
      return SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>.failure(snapRes.error!);
    }

    if (resolvedSources.isNotEmpty) {
      final prevMainChangeId = (await cliRunner.readShortChangeId()) ?? '';

      final newRes = await cliRunner.newWorkingCopy(
        parents: <String>[target.workingChangeId, ...resolvedSources],
        message: 'agent-os: integrate changes into ${target.id}',
      );
      if (!newRes.ok) {
        return SyscallResult<
            ({
              JjWorkspaceRevisionStatus primary,
              List<JjWorkspaceRevisionStatus> cascaded,
              String opId,
            })>.failure(newRes.error!);
      }

      final mergeIdRes = await cliRunner.run(<String>[
        'log',
        '--no-graph',
        '-r',
        '@',
        '--ignore-working-copy',
        '-T',
        'change_id.short(12)',
      ]);
      if (!mergeIdRes.ok) {
        return SyscallResult<
            ({
              JjWorkspaceRevisionStatus primary,
              List<JjWorkspaceRevisionStatus> cascaded,
              String opId,
            })>.failure(mergeIdRes.error!);
      }
      final mergeChangeId = (mergeIdRes.value!.stdout as String).trim();

      final restoreRes = await cliRunner.run(<String>[
        'restore',
        '--from',
        mergeChangeId,
        '--into',
        target.workingChangeId,
      ]);
      if (!restoreRes.ok) {
        return SyscallResult<
            ({
              JjWorkspaceRevisionStatus primary,
              List<JjWorkspaceRevisionStatus> cascaded,
              String opId,
            })>.failure(restoreRes.error!);
      }

      if (prevMainChangeId.isNotEmpty && prevMainChangeId != mergeChangeId) {
        await cliRunner.run(<String>['edit', prevMainChangeId]);
      }

      final toAbandon = <String>[
        if (mergeChangeId.isNotEmpty &&
            mergeChangeId != target.workingChangeId)
          mergeChangeId,
        if (abandonSourceChanges)
          ...resolvedSources.where(
            (id) =>
                id != target.workingChangeId &&
                id != prevMainChangeId &&
                id != txContext.parentChangeId &&
                id != txContext.anchorWorkingChangeId,
          ),
      ];
      if (toAbandon.isNotEmpty) {
        final abandonRes = await cliRunner.abandon(toAbandon);
        if (!abandonRes.ok) {
          return SyscallResult<
              ({
                JjWorkspaceRevisionStatus primary,
                List<JjWorkspaceRevisionStatus> cascaded,
                String opId,
              })>.failure(abandonRes.error!);
        }
      }

      if (targetWsExists) {
        final updateTargetWsRes = await cliRunner.updateStale(
          repositoryPath: targetWsRoot,
        );
        if (!updateTargetWsRes.ok &&
            !JjWorkspaceOps.isStaleWorkingCopyError(
              updateTargetWsRes.error!.message,
            )) {
          return SyscallResult<
              ({
                JjWorkspaceRevisionStatus primary,
                List<JjWorkspaceRevisionStatus> cascaded,
                String opId,
              })>.failure(updateTargetWsRes.error!);
        }
      }
    }

    final opRes = await cliRunner.readCurrentOpId();
    final opId = opRes.ok ? opRes.value! : '';

    final selfRes = await inspectWorkspaceRevisionLocked(target: target);
    if (!selfRes.ok) {
      return SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>.failure(selfRes.error!);
    }

    final cascadeRes = await cascadeUpdateStaleForTargetsLocked(
      descendants: descendants,
      initialOpId: opId,
    );
    if (!cascadeRes.ok) {
      return SyscallResult<
          ({
            JjWorkspaceRevisionStatus primary,
            List<JjWorkspaceRevisionStatus> cascaded,
            String opId,
          })>.failure(cascadeRes.error!);
    }

    return SyscallResult<
        ({
          JjWorkspaceRevisionStatus primary,
          List<JjWorkspaceRevisionStatus> cascaded,
          String opId,
        })>.success(
      (
        primary: selfRes.value!,
        cascaded: cascadeRes.value!.cascaded,
        opId: cascadeRes.value!.opId,
      ),
    );
  }
}
