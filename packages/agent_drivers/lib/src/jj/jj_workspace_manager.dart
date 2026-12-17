import 'dart:async';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../audit/file_audit_log_sink.dart';
import '../common/host_path_utils.dart';
import 'jj_cli_runner.dart';
import 'jj_workspace_ops.dart';

/// Lock-free Jujutsu workspace allocation, re-attachment, stale recovery, and cleanup manager ([D-307], [D-311], [D-905], [D-1307]).
///
/// Consolidates the 4 workspace allocation pathways (worker, stacked task,
/// Kanban card, and card re-attach) onto a single shared helper while relying
/// exclusively on [cliRunner]. All `*Locked` methods assume the caller already
/// holds Level 2 (`JjDriver._mutex`).
class JjWorkspaceManager {
  const JjWorkspaceManager({
    required this.cliRunner,
    required this.txContext,
    required this.workspaceHostRoot,
  });

  final JjCliRunner cliRunner;
  final JjTxContext txContext;
  final String workspaceHostRoot;

  /// Resolves a base change ID without advancing main `@` ([D-905] §4.2).
  ///
  /// When `@` is empty and `@-` is not `root()`, returns `@-`; otherwise returns `@`.
  Future<SyscallResult<String>> resolveNonDestructiveBaseChangeIdLocked() async {
    final wcRes = await cliRunner.logJson(
      revset: '@',
      ignoreWorkingCopy: true,
    );
    if (!wcRes.ok) {
      return SyscallResult<String>.failure(wcRes.error!);
    }
    if (wcRes.value!.isEmpty) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'jj log -r @ returned no commit metadata.',
          recoverable: false,
        ),
      );
    }
    final wc = wcRes.value!.first;
    final wcChangeId = (wc['change_id'] as String?)?.trim() ?? '';
    if (wcChangeId.isEmpty) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'jj log -r @ returned an empty change_id.',
          recoverable: false,
        ),
      );
    }

    final isEmpty = wc['empty'] == true;
    final hasConflict = wc['conflict'] == true;
    final parents =
        wc['parents'] is List ? (wc['parents'] as List) : const <Object?>[];

    // A 2+ parent merge commit @ has `empty == true` when clean, so descending
    // to `@- & ~root()` would drop secondary merge ancestors ([D-1804]).
    if (isEmpty && parents.length <= 1 && !hasConflict) {
      final parentRes = await cliRunner.logLines(
        revset: '@- & ~root()',
        template: r'change_id.short(12) ++ "\n"',
      );
      if (parentRes.ok && parentRes.value!.isNotEmpty) {
        return SyscallResult<String>.success(parentRes.value!.first);
      }
    }

    return SyscallResult<String>.success(wcChangeId);
  }

  /// Resolves the latest committed mainline base `change_id`, excluding any
  /// uncommitted single-parent WIP edit `H` on `@` ([D-1804]).
  ///
  /// Rules:
  /// 1. If `@` has `>= 2` parents and no conflicts, `@` itself is the committed merge tip.
  /// 2. Otherwise, returns `@- & ~root()` when present.
  /// 3. In a 0-commit repo where `@-` is `root()`, returns `@` if empty, or `'root()'`
  ///    if `@` holds uncommitted WIP `H` so new cards branch as siblings of `H`.
  Future<SyscallResult<String>> resolveLatestCommittedMainlineBaseLocked({
    bool ignoreWorkingCopy = true,
  }) async {
    final wcRes = await cliRunner.logJson(
      revset: '@',
      ignoreWorkingCopy: ignoreWorkingCopy,
      autoUpdateStale: !ignoreWorkingCopy,
    );
    if (!wcRes.ok) {
      return SyscallResult<String>.failure(wcRes.error!);
    }
    if (wcRes.value!.isEmpty) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'jj log -r @ returned no commit metadata.',
          recoverable: false,
        ),
      );
    }
    final wc = wcRes.value!.first;
    final wcChangeId = (wc['change_id'] as String?)?.trim() ?? '';
    if (wcChangeId.isEmpty) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'jj log -r @ returned an empty change_id.',
          recoverable: false,
        ),
      );
    }

    final isEmpty = wc['empty'] == true;
    final hasConflict = wc['conflict'] == true;
    final parents =
        wc['parents'] is List ? (wc['parents'] as List) : const <Object?>[];

    if (parents.length >= 2 && !hasConflict) {
      return SyscallResult<String>.success(wcChangeId);
    }

    final parentRes = await cliRunner.logLines(
      revset: '@- & ~root()',
      template: r'change_id.short(12) ++ "\n"',
    );
    if (!parentRes.ok) {
      return SyscallResult<String>.failure(parentRes.error!);
    }
    if (parentRes.value!.isNotEmpty) {
      return SyscallResult<String>.success(parentRes.value!.first);
    }

    return SyscallResult<String>.success(isEmpty ? wcChangeId : 'root()');
  }

  /// Validates [targetChangeId] before `reattachCardWorkspace` ([D-1910]).
  static SyscallResult<String> validateReattachTargetRev(
    String targetChangeId,
  ) {
    final trimmedRev = targetChangeId.trim();
    if (trimmedRev.isEmpty || trimmedRev.startsWith('-')) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message: 'targetChangeId must be a non-empty non-flag revision.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<String>.success(trimmedRev);
  }

  /// Validates [workspaceName] against the safe named-workspace pattern ([D-2004]).
  static SyscallError? validateNamedWorkspaceName(String workspaceName) {
    if (!JjWorkspaceOps.validWorkspaceNamePattern.hasMatch(workspaceName)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_WORKSPACE_NAME',
        message:
            'Invalid workspaceName "$workspaceName": must match ${JjWorkspaceOps.validWorkspaceNamePattern.pattern}.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Validates that [workspaceRoot] is non-empty and distinct from [workspaceHostRoot] ([D-2004]).
  static SyscallError? validateNamedWorkspaceRoot(
    String workspaceRoot, {
    required String workspaceHostRoot,
  }) {
    final trimmed = workspaceRoot.trim();
    if (trimmed.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_WORKSPACE_ROOT',
        message: 'workspaceRoot must be a non-empty host directory path.',
        recoverable: true,
      );
    }
    final normalized = p.normalize(p.absolute(trimmed));
    final hostNormalized = p.normalize(p.absolute(workspaceHostRoot.trim()));
    if (HostPathUtils.pathsEqual(normalized, hostNormalized)) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_WORKSPACE_ROOT',
        message:
            'workspaceRoot must be distinct from the main workspaceHostRoot.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Validates and resolves an explicit [baseChangeId] into a short `change_id` ([D-1910]).
  Future<SyscallResult<String>> _resolveExplicitBaseChangeIdLocked(
    String baseChangeId,
  ) async {
    final trimmed = baseChangeId.trim();
    if (trimmed.startsWith('-')) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message: 'baseChangeId must not start with "-".',
          recoverable: true,
        ),
      );
    }
    return cliRunner.resolveSingleShortChangeId(rev: trimmed);
  }

  /// Shared core for preparing directory, running `jj workspace add`, and inspecting `@` & `op_id`.
  Future<SyscallResult<AllocatedWorkspace>> _createAndInspectWorkspaceLocked({
    required String workspaceName,
    required String workspaceRoot,
    required String baseChangeId,
    required List<String> addArgs,
    required String emptyStatusLabel,
  }) async {
    final wsParent = Directory(p.dirname(workspaceRoot));
    if (!wsParent.existsSync()) {
      wsParent.createSync(recursive: true);
    }
    final existingDir = Directory(workspaceRoot);
    if (existingDir.existsSync()) {
      await deleteDirectoryWithRetry(existingDir);
    }

    final addRes = await cliRunner.run(addArgs);
    if (!addRes.ok) {
      return SyscallResult<AllocatedWorkspace>.failure(addRes.error!);
    }

    final wcRes = await cliRunner.logJson(
      revset: '@',
      ignoreWorkingCopy: true,
      repositoryPath: workspaceRoot,
    );
    if (!wcRes.ok) {
      return SyscallResult<AllocatedWorkspace>.failure(wcRes.error!);
    }
    if (wcRes.value!.isEmpty) {
      return SyscallResult<AllocatedWorkspace>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_WORKSPACE_STATUS',
          message: '$emptyStatusLabel returned no @ commit metadata.',
          recoverable: false,
        ),
      );
    }
    final wc = wcRes.value!.first;
    final workingChangeId = (wc['change_id'] as String?)?.trim() ?? '';
    final commitId = (wc['commit_id'] as String?)?.trim() ?? '';

    final opRes = await cliRunner.readCurrentOpId(repositoryPath: workspaceRoot);
    final currentOpId = opRes.ok ? opRes.value! : '';

    return SyscallResult<AllocatedWorkspace>.success(
      AllocatedWorkspace(
        workspaceName: workspaceName,
        workspaceRoot: workspaceRoot,
        baseChangeId: baseChangeId,
        workingChangeId: workingChangeId,
        commitId: commitId,
        currentOpId: currentOpId,
      ),
    );
  }

  /// Allocates an isolated `--no-colocate` worker workspace ([D-307], [D-813]).
  Future<SyscallResult<AllocatedWorkspace>> allocateWorkerWorkspaceLocked({
    required Pid pid,
    String? sessionShortId,
    String? baseChangeId,
    String? description,
    required Future<SyscallResult<({JjTxContext context, bool alreadyActive})>>
            Function({String? description})
        ensureActiveTransactionLocked,
  }) async {
    ensureAgentOsGitignoreSync(workspaceHostRoot);

    final String effectiveBase;
    if (baseChangeId != null && baseChangeId.trim().isNotEmpty) {
      final baseRes = await _resolveExplicitBaseChangeIdLocked(baseChangeId);
      if (!baseRes.ok) {
        return SyscallResult<AllocatedWorkspace>.failure(baseRes.error!);
      }
      effectiveBase = baseRes.value!;
    } else {
      if (txContext.state == TxState.readOnly) {
        final txRes = await ensureActiveTransactionLocked(
          description: description,
        );
        if (!txRes.ok) {
          return SyscallResult<AllocatedWorkspace>.failure(txRes.error!);
        }
      }
      effectiveBase = txContext.workingChangeId!;
    }

    final wsName = JjWorkspaceOps.workspaceNameForPid(
      pid,
      sessionShortId: sessionShortId,
    );
    final wsRoot = JjWorkspaceOps.workspaceRootForPid(
      workspaceHostRoot,
      pid,
      sessionShortId: sessionShortId,
    );
    return _createAndInspectWorkspaceLocked(
      workspaceName: wsName,
      workspaceRoot: wsRoot,
      baseChangeId: effectiveBase,
      addArgs: JjWorkspaceOps.buildWorkspaceAddArgs(
        workspaceRoot: wsRoot,
        workspaceName: wsName,
        baseChangeId: effectiveBase,
        description: description,
      ),
      emptyStatusLabel: 'Allocated workspace',
    );
  }

  /// Allocates an isolated `--no-colocate` Stacked Changes task workspace ([D-311]).
  Future<SyscallResult<AllocatedWorkspace>> allocateTaskWorkspaceLocked({
    required String taskId,
    String? baseChangeId,
    String? description,
    required Future<SyscallResult<({JjTxContext context, bool alreadyActive})>>
            Function({String? description})
        ensureActiveTransactionLocked,
  }) async {
    ensureAgentOsGitignoreSync(workspaceHostRoot);

    final String effectiveBase;
    if (baseChangeId != null && baseChangeId.trim().isNotEmpty) {
      final baseRes = await _resolveExplicitBaseChangeIdLocked(baseChangeId);
      if (!baseRes.ok) {
        return SyscallResult<AllocatedWorkspace>.failure(baseRes.error!);
      }
      effectiveBase = baseRes.value!;
    } else {
      if (txContext.state == TxState.readOnly) {
        final txRes = await ensureActiveTransactionLocked(
          description: description,
        );
        if (!txRes.ok) {
          return SyscallResult<AllocatedWorkspace>.failure(txRes.error!);
        }
      }
      effectiveBase = txContext.workingChangeId!;
    }

    final wsName = JjWorkspaceOps.taskWorkspaceName(taskId);
    final wsRoot = JjWorkspaceOps.taskWorkspaceRoot(workspaceHostRoot, taskId);
    return _createAndInspectWorkspaceLocked(
      workspaceName: wsName,
      workspaceRoot: wsRoot,
      baseChangeId: effectiveBase,
      addArgs: JjWorkspaceOps.buildWorkspaceAddArgs(
        workspaceRoot: wsRoot,
        workspaceName: wsName,
        baseChangeId: effectiveBase,
        description: description ?? 'task($taskId)',
      ),
      emptyStatusLabel: 'Allocated task workspace',
    );
  }

  /// Allocates an isolated `--no-colocate` Kanban card workspace without advancing main `@` ([D-905] §4.2).
  Future<SyscallResult<AllocatedWorkspace>> allocateCardWorkspaceLocked({
    required String cardId,
    String? baseChangeId,
    String? description,
  }) async {
    ensureAgentOsGitignoreSync(workspaceHostRoot);

    final String effectiveBase;
    if (baseChangeId != null && baseChangeId.trim().isNotEmpty) {
      final baseRes = await _resolveExplicitBaseChangeIdLocked(baseChangeId);
      if (!baseRes.ok) {
        return SyscallResult<AllocatedWorkspace>.failure(baseRes.error!);
      }
      effectiveBase = baseRes.value!;
    } else {
      final baseRes = await resolveLatestCommittedMainlineBaseLocked(
        ignoreWorkingCopy: false,
      );
      if (!baseRes.ok) {
        return SyscallResult<AllocatedWorkspace>.failure(baseRes.error!);
      }
      effectiveBase = baseRes.value!;
    }

    final wsName = JjWorkspaceOps.cardWorkspaceName(cardId);
    final wsRoot = JjWorkspaceOps.cardWorkspaceRoot(workspaceHostRoot, cardId);
    return _createAndInspectWorkspaceLocked(
      workspaceName: wsName,
      workspaceRoot: wsRoot,
      baseChangeId: effectiveBase,
      addArgs: JjWorkspaceOps.buildWorkspaceAddArgs(
        workspaceRoot: wsRoot,
        workspaceName: wsName,
        baseChangeId: effectiveBase,
        description: description ?? 'card($cardId)',
      ),
      emptyStatusLabel: 'Allocated card workspace',
    );
  }

  /// Re-attaches a card workspace directory whose host folder was deleted externally ([D-905] §4.3 Case B).
  Future<SyscallResult<AllocatedWorkspace>> reattachCardWorkspaceLocked({
    required String workspaceName,
    required String workspaceRoot,
    required String trimmedRev,
  }) async {
    ensureAgentOsGitignoreSync(workspaceHostRoot);

    final verifyRes = await cliRunner.run(<String>[
      'log',
      '--no-graph',
      '-r',
      trimmedRev,
      '--ignore-working-copy',
      '-T',
      JjCliRunner.commitJsonTemplate,
    ]);
    if (!verifyRes.ok) {
      return SyscallResult<AllocatedWorkspace>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_TARGET_NOT_FOUND',
          message:
              'Change "$trimmedRev" not found while reattaching workspace "$workspaceName".',
          recoverable: false,
        ),
      );
    }

    // Forget stale registration if present (ignore errors if already absent).
    await cliRunner.workspaceForget(workspaceName);

    final normalizedRoot = p.normalize(p.absolute(workspaceRoot));
    return _createAndInspectWorkspaceLocked(
      workspaceName: workspaceName,
      workspaceRoot: normalizedRoot,
      baseChangeId: trimmedRev,
      addArgs: <String>[
        'workspace',
        'add',
        '--no-colocate',
        '--name',
        workspaceName,
        '-r',
        trimmedRev,
        normalizedRoot,
      ],
      emptyStatusLabel: 'Reattached card workspace',
    );
  }

  /// Allocates an isolated `--no-colocate` named workspace ([D-2004]).
  Future<SyscallResult<AllocatedWorkspace>> allocateNamedWorkspaceLocked({
    required String workspaceName,
    required String workspaceRoot,
    String? baseChangeId,
    JjDefaultBaseStrategy defaultBaseStrategy =
        JjDefaultBaseStrategy.latestCommittedMainline,
    String? description,
    required Future<SyscallResult<({JjTxContext context, bool alreadyActive})>>
            Function({String? description})
        ensureActiveTransactionLocked,
  }) async {
    ensureAgentOsGitignoreSync(workspaceHostRoot);
    final normalizedRoot = p.normalize(p.absolute(workspaceRoot.trim()));

    final String effectiveBase;
    if (baseChangeId != null && baseChangeId.trim().isNotEmpty) {
      final baseRes = await _resolveExplicitBaseChangeIdLocked(baseChangeId);
      if (!baseRes.ok) {
        return SyscallResult<AllocatedWorkspace>.failure(baseRes.error!);
      }
      effectiveBase = baseRes.value!;
    } else if (defaultBaseStrategy ==
        JjDefaultBaseStrategy.activeTransactionWorkingChange) {
      final txRes = await ensureActiveTransactionLocked(
        description: description,
      );
      if (!txRes.ok) {
        return SyscallResult<AllocatedWorkspace>.failure(txRes.error!);
      }
      final working =
          txRes.value!.context.workingChangeId ?? txContext.workingChangeId;
      if (working == null || working.trim().isEmpty) {
        return const SyscallResult<AllocatedWorkspace>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'NO_ACTIVE_WORKING_CHANGE',
            message:
                'Cannot branch from active transaction: workingChangeId is unavailable.',
            recoverable: true,
          ),
        );
      }
      effectiveBase = working.trim();
    } else {
      final baseRes = await resolveLatestCommittedMainlineBaseLocked(
        ignoreWorkingCopy: false,
      );
      if (!baseRes.ok) {
        return SyscallResult<AllocatedWorkspace>.failure(baseRes.error!);
      }
      effectiveBase = baseRes.value!;
    }

    return _createAndInspectWorkspaceLocked(
      workspaceName: workspaceName,
      workspaceRoot: normalizedRoot,
      baseChangeId: effectiveBase,
      addArgs: JjWorkspaceOps.buildWorkspaceAddArgs(
        workspaceRoot: normalizedRoot,
        workspaceName: workspaceName,
        baseChangeId: effectiveBase,
        description: description,
      ),
      emptyStatusLabel: 'Allocated named workspace',
    );
  }

  /// Re-attaches an existing named workspace onto [trimmedRev] ([D-2004]).
  Future<SyscallResult<AllocatedWorkspace>> reattachNamedWorkspaceLocked({
    required String workspaceName,
    required String workspaceRoot,
    required String trimmedRev,
  }) async {
    ensureAgentOsGitignoreSync(workspaceHostRoot);

    final verifyRes = await cliRunner.run(<String>[
      'log',
      '--no-graph',
      '-r',
      trimmedRev,
      '--ignore-working-copy',
      '-T',
      JjCliRunner.commitJsonTemplate,
    ]);
    if (!verifyRes.ok) {
      return SyscallResult<AllocatedWorkspace>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_TARGET_NOT_FOUND',
          message:
              'Change "$trimmedRev" not found while reattaching workspace "$workspaceName".',
          recoverable: false,
        ),
      );
    }

    await cliRunner.workspaceForget(workspaceName);

    final normalizedRoot = p.normalize(p.absolute(workspaceRoot.trim()));
    return _createAndInspectWorkspaceLocked(
      workspaceName: workspaceName,
      workspaceRoot: normalizedRoot,
      baseChangeId: trimmedRev,
      addArgs: <String>[
        'workspace',
        'add',
        '--no-colocate',
        '--name',
        workspaceName,
        '-r',
        trimmedRev,
        normalizedRoot,
      ],
      emptyStatusLabel: 'Reattached named workspace',
    );
  }

  /// Forgets a named workspace and optionally abandons [workingChangeId] ([D-2004]).
  Future<String> removeNamedWorkspaceLocked({
    required String workspaceName,
    String? workingChangeId,
    bool abandonChange = false,
  }) async {
    await cliRunner.workspaceForget(workspaceName);
    if (abandonChange &&
        workingChangeId != null &&
        workingChangeId.trim().isNotEmpty) {
      await cliRunner.abandon(<String>[workingChangeId.trim()]);
    }
    final opRes = await cliRunner.readCurrentOpId();
    return opRes.ok ? opRes.value! : '';
  }

  /// Snapshots (when `!abandonChange`), forgets, and optionally abandons a worker workspace.
  Future<({String? finalChangeId, String? finalCommitId})>
      cleanupWorkerWorkspaceLocked({
    required String workspaceName,
    required String workspaceRoot,
    String? workingChangeId,
    String? baseChangeId,
    required bool abandonChange,
  }) async {
    String? finalChangeId = workingChangeId;
    String? finalCommitId;

    if (!abandonChange && Directory(workspaceRoot).existsSync()) {
      final wcRes = await cliRunner.logJson(
        revset: '@',
        ignoreWorkingCopy: false,
        autoUpdateStale: true,
        repositoryPath: workspaceRoot,
      );
      if (wcRes.ok && wcRes.value!.isNotEmpty) {
        final wc = wcRes.value!.first;
        final cId = (wc['change_id'] as String?)?.trim();
        final comId = (wc['commit_id'] as String?)?.trim();
        if (cId != null && cId.isNotEmpty) {
          finalChangeId = cId;
        }
        if (comId != null && comId.isNotEmpty) {
          finalCommitId = comId;
        }
      }
    }

    await cliRunner.workspaceForget(workspaceName);

    if (abandonChange &&
        finalChangeId != null &&
        finalChangeId.isNotEmpty &&
        finalChangeId != baseChangeId) {
      await cliRunner.abandon(<String>[finalChangeId]);
    }

    return (
      finalChangeId: finalChangeId,
      finalCommitId: abandonChange ? null : finalCommitId,
    );
  }

  /// Forgets a task/card workspace and optionally abandons [workingChangeId].
  Future<String> removeTaskWorkspaceLocked({
    required String workspaceName,
    String? workingChangeId,
    bool abandonChange = false,
  }) async {
    await cliRunner.workspaceForget(workspaceName);
    if (abandonChange &&
        workingChangeId != null &&
        workingChangeId.trim().isNotEmpty) {
      await cliRunner.abandon(<String>[workingChangeId.trim()]);
    }
    final opRes = await cliRunner.readCurrentOpId();
    return opRes.ok ? opRes.value! : '';
  }

  /// Lists registered Jujutsu workspaces non-destructively ([D-307]).
  Future<SyscallResult<List<Map<String, dynamic>>>> listWorkspacesLocked() async {
    final res = await cliRunner.run(JjWorkspaceOps.buildWorkspaceListArgs());
    if (!res.ok) {
      return SyscallResult<List<Map<String, dynamic>>>.failure(res.error!);
    }
    return SyscallResult<List<Map<String, dynamic>>>.success(
      JjWorkspaceOps.parseWorkspaceListJsonLines(res.value!.stdout as String),
    );
  }

  /// Runs `jj workspace update-stale` and returns the latest `op_id` ([D-905], [D-912]).
  Future<SyscallResult<String>> updateStaleWorkspaceLocked({
    String? repositoryPath,
  }) async {
    final res = await cliRunner.updateStale(repositoryPath: repositoryPath);
    if (!res.ok) {
      return SyscallResult<String>.failure(res.error!);
    }
    final opRes = await cliRunner.readCurrentOpId(
      repositoryPath: repositoryPath,
    );
    return SyscallResult<String>.success(opRes.ok ? opRes.value! : '');
  }

  /// Deletes [dir] recursively with Windows file-lock retry backoff.
  static Future<bool> deleteDirectoryWithRetry(Directory dir) async {
    if (!dir.existsSync()) {
      return true;
    }
    const delaysMs = <int>[50, 100, 150, 250, 400];
    for (var attempt = 0; attempt <= delaysMs.length; attempt++) {
      try {
        await dir.delete(recursive: true);
        if (!dir.existsSync()) {
          return true;
        }
      } on FileSystemException {
        if (attempt < delaysMs.length) {
          await Future<void>.delayed(Duration(milliseconds: delaysMs[attempt]));
        }
      }
    }
    return !dir.existsSync();
  }
}
