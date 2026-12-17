import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../audit/file_audit_log_sink.dart';
import 'jj_cli_runner.dart';
import 'jj_stacked_merge_ops.dart';

/// Lock-free Jujutsu read & CoW transaction state machine manager ([D-003], [D-014], [D-015], [D-1307]).
///
/// All `*Locked` methods assume the caller already holds Level 2 (`JjDriver._mutex`).
/// Internally they call only [cliRunner] and [stackedOps], never acquiring a mutex.
class JjTxManager {
  const JjTxManager({
    required this.cliRunner,
    required this.txContext,
    required this.workspaceHostRoot,
    required this.stackedOps,
  });

  final JjCliRunner cliRunner;
  final JjTxContext txContext;
  final String workspaceHostRoot;
  final JjStackedMergeOps stackedOps;

  static final RegExp opIdPattern = RegExp(r'^[0-9a-fA-F]{4,128}$');

  /// Determines whether `--ignore-working-copy` must be passed for a read operation ([D-003], [D-014]).
  bool shouldIgnoreWorkingCopy({
    String? rev,
    String? revset,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
  }) {
    if (forceIgnoreWorkingCopy) {
      return true;
    }
    if (txContext.state == TxState.readOnly) {
      return true;
    }
    if (atOp != null && atOp.trim().isNotEmpty) {
      return true;
    }
    if (rev != null && rev.trim() != '@') {
      return true;
    }
    if (revset != null && revset.trim() != '@') {
      return true;
    }
    return false;
  }

  /// Validates an optional hexadecimal `op_id` argument.
  static SyscallError? validateOptionalAtOp(
    String? atOp, {
    String fieldName = 'atOp',
  }) {
    if (atOp == null) {
      return null;
    }
    final trimmed = atOp.trim();
    if (trimmed.isEmpty || !opIdPattern.hasMatch(trimmed)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_OP_ID',
        message:
            'Argument "$fieldName" ("$atOp") must be a hexadecimal operation ID.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Validates arguments for `sys_jj_log` and returns the trimmed revset ([D-1910]).
  static SyscallResult<String> validateLogArgs({
    required String revset,
    required int limit,
    String? atOp,
  }) {
    final trimmedRevset = revset.trim();
    if (trimmedRevset.isEmpty || trimmedRevset.startsWith('-')) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVSET',
          message: 'Argument "revset" must be a valid non-flag revset string.',
          recoverable: true,
        ),
      );
    }
    if (limit < 1 || limit > 500) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_LIMIT',
          message: 'Argument "limit" must be between 1 and 500 (got $limit).',
          recoverable: true,
        ),
      );
    }
    final opValidation = validateOptionalAtOp(atOp);
    if (opValidation != null) {
      return SyscallResult<String>.failure(opValidation);
    }
    return SyscallResult<String>.success(trimmedRevset);
  }

  /// Validates arguments and resolves VFS paths for `sys_jj_diff` ([D-1910]).
  static SyscallResult<({String trimmedRev, List<String> resolvedRelPaths})>
      validateDiffArgs({
    required String rev,
    List<String>? paths,
    String? atOp,
    required VfsNamespace namespace,
  }) {
    final trimmedRev = rev.trim();
    if (trimmedRev.isEmpty || trimmedRev.startsWith('-')) {
      return const SyscallResult<
          ({String trimmedRev, List<String> resolvedRelPaths})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message: 'Argument "rev" must be a valid non-flag revision string.',
          recoverable: true,
        ),
      );
    }
    final opValidation = validateOptionalAtOp(atOp);
    if (opValidation != null) {
      return SyscallResult<
          ({String trimmedRev, List<String> resolvedRelPaths})>.failure(
        opValidation,
      );
    }

    final resolvedRelPaths = <String>[];
    if (paths != null) {
      for (final rawPath in paths) {
        final vfsRes = namespace.resolveVirtualPath(
          rawPath,
          allowRoot: true,
          checkProtected: true,
          checkSymlinks: true,
        );
        if (!vfsRes.ok) {
          return SyscallResult<
              ({String trimmedRev, List<String> resolvedRelPaths})>.failure(
            vfsRes.error!,
          );
        }
        final resolved = vfsRes.value!;
        resolvedRelPaths.add(
          resolved.isRoot ? '.' : resolved.relativeSegments.join('/'),
        );
      }
    }
    return SyscallResult<
        ({String trimmedRev, List<String> resolvedRelPaths})>.success(
      (trimmedRev: trimmedRev, resolvedRelPaths: resolvedRelPaths),
    );
  }

  /// Validates the message argument for `sys_tx_describe` ([D-1910]).
  static SyscallError? validateTxDescribeArgs(String message) {
    if (message.trim().isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_ARGS',
        message: 'Argument "message" must be a non-empty string.',
        recoverable: true,
      );
    }
    return null;
  }

  /// Precondition check ensuring [pcb] currently has an active CoW transaction.
  static SyscallError? requireActiveTx(ProcessControlBlock pcb) {
    if (pcb.jjContext.state != TxState.active) {
      return const SyscallError(
        code: SyscallErrorCode.econflict,
        reason: 'NO_ACTIVE_TRANSACTION',
        message:
            'No active isolated working-change transaction (TxState != active). Call sys_tx_begin or edit a file first.',
        recoverable: true,
        hint:
            'Call sys_tx_begin before calling sys_tx_describe or sys_tx_squash.',
      );
    }
    return null;
  }

  /// Resolves [targetOpId] against [txCtx]'s session checkpoint allowlist.
  static SyscallResult<String> resolveAllowedRollbackOpId(
    JjTxContext txCtx, {
    String? targetOpId,
  }) {
    if (targetOpId == null) {
      final base = txCtx.baseOpId;
      if (base == null ||
          base.isEmpty ||
          !txCtx.allowedCheckpointOpIds.contains(base)) {
        return const SyscallResult<String>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'INVALID_OR_PRE_SESSION_OP_ID',
            message:
                'No session checkpoint op_id has been recorded yet; rollback is denied.',
            recoverable: true,
            hint: 'Start a transaction or perform an edit before rolling back.',
          ),
        );
      }
      return SyscallResult<String>.success(base);
    }

    final normalized = targetOpId.trim().toLowerCase();
    for (final allowed in txCtx.allowedCheckpointOpIds) {
      if (allowed.toLowerCase() == normalized) {
        return SyscallResult<String>.success(allowed);
      }
    }
    if (normalized.length >= 12) {
      final prefixMatches = txCtx.allowedCheckpointOpIds
          .where((id) => id.toLowerCase().startsWith(normalized))
          .toList(growable: false);
      if (prefixMatches.length == 1) {
        return SyscallResult<String>.success(prefixMatches.first);
      }
    }

    return SyscallResult<String>.failure(
      SyscallError(
        code: SyscallErrorCode.eacces,
        reason: 'INVALID_OR_PRE_SESSION_OP_ID',
        message:
            'Operation ID "$targetOpId" is not a checkpoint recorded during this session and cannot be restored.',
        recoverable: true,
        hint:
            'Omit targetOpId to restore to the session baseOpId, or pass an op_id recorded in this session.',
      ),
    );
  }

  /// Non-destructively reads the current `jjChangeId` and `jjOpId` for Stage 8 audit logs ([D-010], [D-014]).
  Future<JjAuditInfo> getAuditInfoLocked() async {
    final opRes = await cliRunner.readCurrentOpId();
    if (!opRes.ok) {
      return JjAuditInfo(
        jjChangeId: txContext.workingChangeId,
        jjOpId: txContext.currentOpId,
      );
    }
    final opId = opRes.value!;
    final changeId =
        (await cliRunner.readShortChangeId()) ?? txContext.workingChangeId;

    if (opId.isNotEmpty) {
      txContext.currentOpId = opId;
    }
    if (changeId != null && changeId.isNotEmpty) {
      txContext.workingChangeId = changeId;
    }

    return JjAuditInfo(
      jjChangeId: (changeId == null || changeId.isEmpty) ? null : changeId,
      jjOpId: opId.isEmpty ? null : opId,
    );
  }

  /// Non-destructively reads process-specific `jjChangeId` and `jjOpId` for Stage 8 audit logs ([D-305]).
  Future<JjAuditInfo> getAuditInfoForIsolatedProcessLocked(
    ProcessControlBlock pcb,
  ) async {
    final opRes = await cliRunner.readCurrentOpId();
    final opId = opRes.ok ? opRes.value! : (pcb.jjContext.currentOpId ?? '');

    String? changeId = pcb.jjContext.workingChangeId;
    final wsRoot = pcb.jjWorkspaceRoot;
    if (wsRoot != null && Directory(wsRoot).existsSync()) {
      final parsed = await cliRunner.readShortChangeId(repositoryPath: wsRoot);
      if (parsed != null && parsed.isNotEmpty) {
        changeId = parsed;
        pcb.jjContext.workingChangeId = parsed;
      }
    }
    if (opId.isNotEmpty) {
      pcb.jjContext.currentOpId = opId;
    }

    return JjAuditInfo(
      jjChangeId: (changeId == null || changeId.isEmpty) ? null : changeId,
      jjOpId: opId.isEmpty ? null : opId,
    );
  }

  /// Explicitly triggers a single-workspace working-copy snapshot for [pcb] and updates
  /// `pcb.jjContext` / [txContext] without mutating any task ledger ([D-308], [D-1323]).
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopySnapshotForPcbLocked(
    ProcessControlBlock pcb,
  ) async {
    final targetRoot = pcb.jjWorkspaceRoot;
    final opRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
      repositoryPath: targetRoot,
    );
    if (!opRes.ok) {
      return SyscallResult<JjAuditInfo>.failure(opRes.error!);
    }
    final opId = opRes.value!;

    final logRes = await cliRunner.run(<String>[
      'log',
      '--no-graph',
      '-r',
      '@',
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ], repositoryPath: targetRoot);
    if (!logRes.ok) {
      return SyscallResult<JjAuditInfo>.failure(logRes.error!);
    }
    final changeId = (logRes.value!.stdout as String).trim();

    pcb.jjContext.updateSnapshot(
      currentOpId: opId.isEmpty ? null : opId,
      workingChangeId: changeId.isEmpty ? null : changeId,
    );
    if (!pcb.hasIsolatedJjWorkspace) {
      txContext.updateSnapshot(
        currentOpId: opId.isEmpty ? null : opId,
        workingChangeId: changeId.isEmpty ? null : changeId,
      );
    }

    return SyscallResult<JjAuditInfo>.success(
      JjAuditInfo(
        jjChangeId: changeId.isEmpty ? null : changeId,
        jjOpId: opId.isEmpty ? null : opId,
      ),
    );
  }

  /// Reconciles any stale working copy for an isolated PCB workspace before disk mutations ([D-308], [D-905], [D-912]).
  Future<SyscallResult<JjTxContext>> ensureIsolatedPcbWorkspaceReadyLocked(
    ProcessControlBlock pcb,
  ) async {
    final targetRoot = pcb.jjWorkspaceRoot;
    if (targetRoot == null ||
        !Directory(p.join(targetRoot, '.jj')).existsSync()) {
      return SyscallResult<JjTxContext>.success(pcb.jjContext);
    }
    final opRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
      repositoryPath: targetRoot,
    );
    if (!opRes.ok) {
      return SyscallResult<JjTxContext>.failure(opRes.error!);
    }
    final opId = opRes.value!;
    if (opId.isNotEmpty) {
      pcb.jjContext.updateSnapshot(currentOpId: opId);
    }
    return SyscallResult<JjTxContext>.success(pcb.jjContext);
  }

  /// Explicitly triggers a working-copy snapshot and updates [txContext] ([D-003], [D-014]).
  Future<SyscallResult<JjAuditInfo>> syncWorkingCopySnapshotLocked({
    String? repositoryPath,
  }) async {
    final opRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
      repositoryPath: repositoryPath,
    );
    if (!opRes.ok) {
      return SyscallResult<JjAuditInfo>.failure(opRes.error!);
    }
    final opId = opRes.value!;

    final logRes = await cliRunner.run(<String>[
      'log',
      '--no-graph',
      '-r',
      '@',
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ], repositoryPath: repositoryPath);
    if (!logRes.ok) {
      return SyscallResult<JjAuditInfo>.failure(logRes.error!);
    }
    final changeId = (logRes.value!.stdout as String).trim();

    if (repositoryPath == null || repositoryPath.trim().isEmpty) {
      txContext.updateSnapshot(
        currentOpId: opId.isEmpty ? null : opId,
        workingChangeId: changeId.isEmpty ? null : changeId,
      );
    }

    return SyscallResult<JjAuditInfo>.success(
      JjAuditInfo(
        jjChangeId: changeId.isEmpty ? null : changeId,
        jjOpId: opId.isEmpty ? null : opId,
      ),
    );
  }

  /// Reads `@`, `@-`, changed files summary, and current `opId` (`sys_jj_status`) ([D-014], [D-208]).
  Future<SyscallResult<Map<String, dynamic>>> statusLocked({
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    String? repositoryPath,
  }) async {
    final ignoreWc = shouldIgnoreWorkingCopy(
      rev: '@',
      atOp: atOp,
      forceIgnoreWorkingCopy: forceIgnoreWorkingCopy,
    );

    final opRes = await cliRunner.readCurrentOpId(
      atOp: atOp,
      ignoreWorkingCopy: ignoreWc,
      autoUpdateStale: true,
      repositoryPath: repositoryPath,
    );
    if (!opRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(opRes.error!);
    }
    final opId = opRes.value!;

    final wcParsed = await cliRunner.logJson(
      revset: '@',
      atOp: atOp,
      ignoreWorkingCopy: ignoreWc,
      autoUpdateStale: true,
      repositoryPath: repositoryPath,
    );
    if (!wcParsed.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(wcParsed.error!);
    }
    if (wcParsed.value!.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'jj log -r @ returned no commit metadata.',
          recoverable: false,
        ),
      );
    }
    final workingCopy = wcParsed.value!.first;

    Map<String, dynamic>? parentCommit;
    final parentParsed = await cliRunner.logJson(
      revset: '@-',
      atOp: atOp,
      ignoreWorkingCopy: ignoreWc,
      autoUpdateStale: true,
      repositoryPath: repositoryPath,
    );
    if (parentParsed.ok && parentParsed.value!.isNotEmpty) {
      parentCommit = parentParsed.value!.first;
    }

    final diffRes = await cliRunner.diffSummary(
      rev: '@',
      atOp: atOp,
      ignoreWorkingCopy: ignoreWc,
      autoUpdateStale: true,
      repositoryPath: repositoryPath,
    );
    if (!diffRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(diffRes.error!);
    }
    final summaryText = diffRes.value!;
    final changedFiles = JjCliRunner.parseDiffSummary(summaryText);
    final commitId = workingCopy['commit_id'] as String?;

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'opId': opId,
      if (commitId != null && commitId.isNotEmpty) 'commitId': commitId,
      'workingCopy': workingCopy,
      'parent': parentCommit,
      'changedFiles': changedFiles,
      'summary': summaryText,
      'txState': txContext.state.name,
      'ignoredWorkingCopy': ignoreWc,
    });
  }

  /// Reads commit history matching [trimmedRevset] (`sys_jj_log`) ([D-014], [D-208]).
  Future<SyscallResult<Map<String, dynamic>>> logLocked({
    required String trimmedRevset,
    required int limit,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    String? repositoryPath,
  }) async {
    final ignoreWc = shouldIgnoreWorkingCopy(
      revset: trimmedRevset,
      atOp: atOp,
      forceIgnoreWorkingCopy: forceIgnoreWorkingCopy,
    );
    final parsed = await cliRunner.logJson(
      revset: trimmedRevset,
      limit: limit,
      atOp: atOp,
      ignoreWorkingCopy: ignoreWc,
      autoUpdateStale: true,
      repositoryPath: repositoryPath,
    );
    if (!parsed.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(parsed.error!);
    }

    final commits = parsed.value!;
    final commitId = await cliRunner.readCurrentCommitId(
      atOp: atOp,
      repositoryPath: repositoryPath,
    );
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'revset': trimmedRevset,
      'limit': limit,
      'commits': commits,
      'count': commits.length,
      'commitId': ?commitId,
      'ignoredWorkingCopy': ignoreWc,
    });
  }

  /// Reads unified Git-format diff for [trimmedRev] (`sys_jj_diff`) ([D-014], [D-208]).
  Future<SyscallResult<Map<String, dynamic>>> diffLocked({
    required String trimmedRev,
    required List<String> resolvedRelPaths,
    String? atOp,
    bool forceIgnoreWorkingCopy = false,
    String? repositoryPath,
  }) async {
    final ignoreWc = shouldIgnoreWorkingCopy(
      rev: trimmedRev,
      atOp: atOp,
      forceIgnoreWorkingCopy: forceIgnoreWorkingCopy,
    );
    final args = <String>[
      'diff',
      '--git',
      '-r',
      trimmedRev,
      if (ignoreWc) '--ignore-working-copy',
      if (atOp != null && atOp.trim().isNotEmpty) ...<String>[
        '--at-op',
        atOp.trim(),
      ],
      if (resolvedRelPaths.isNotEmpty) ...<String>[
        '--',
        ...resolvedRelPaths,
      ],
    ];

    final res = await cliRunner.runWithAutoUpdateStale(
      args,
      repositoryPath: repositoryPath,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }

    final commitId = await cliRunner.readCurrentCommitId(
      atOp: atOp,
      repositoryPath: repositoryPath,
    );
    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'rev': trimmedRev,
      'diff': res.value!.stdout as String,
      'commitId': ?commitId,
      'ignoredWorkingCopy': ignoreWc,
    });
  }

  /// Atomically ensures an isolated working-copy transaction (`TxState.active`) ([D-003], [D-015]).
  Future<SyscallResult<({JjTxContext context, bool alreadyActive})>>
      ensureActiveTransactionLocked({String? description}) async {
    if (txContext.state == TxState.active) {
      return SyscallResult<({JjTxContext context, bool alreadyActive})>.success(
        (context: txContext, alreadyActive: true),
      );
    }

    ensureAgentOsGitignoreSync(workspaceHostRoot);

    // 1. Snapshot user's current working copy WITHOUT --ignore-working-copy and record baseOpId.
    final snapOpRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
    );
    if (!snapOpRes.ok) {
      return SyscallResult<
          ({JjTxContext context, bool alreadyActive})>.failure(
        snapOpRes.error!,
      );
    }
    final baseOpId = snapOpRes.value!;
    if (baseOpId.isEmpty) {
      return const SyscallResult<
          ({JjTxContext context, bool alreadyActive})>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_OP_ID',
          message: 'jj op log returned an empty operation ID during tx begin.',
          recoverable: false,
        ),
      );
    }

    // 2. Capture the user's current change ID (which will become immutable parent @-).
    final parentChangeRes = await cliRunner.run(<String>[
      'log',
      '--no-graph',
      '-r',
      '@',
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ]);
    if (!parentChangeRes.ok) {
      return SyscallResult<
          ({JjTxContext context, bool alreadyActive})>.failure(
        parentChangeRes.error!,
      );
    }
    final parentChangeId = (parentChangeRes.value!.stdout as String).trim();

    // 3. Split a fresh child working change `@` with `jj new`.
    final effectiveMessage =
        (description != null && description.trim().isNotEmpty)
            ? description.trim()
            : 'agent-os: working change';
    final newRes = await cliRunner.newWorkingCopy(
      message: effectiveMessage,
      autoUpdateStale: true,
    );
    if (!newRes.ok) {
      return SyscallResult<
          ({JjTxContext context, bool alreadyActive})>.failure(
        newRes.error!,
      );
    }

    // 4. Read new `@` change_id and head op_id non-destructively.
    final workChangeRes = await cliRunner.run(<String>[
      'log',
      '--no-graph',
      '-r',
      '@',
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ]);
    if (!workChangeRes.ok) {
      return SyscallResult<
          ({JjTxContext context, bool alreadyActive})>.failure(
        workChangeRes.error!,
      );
    }
    final workingChangeId = (workChangeRes.value!.stdout as String).trim();

    final newOpRes = await cliRunner.readCurrentOpId();
    if (!newOpRes.ok) {
      return SyscallResult<
          ({JjTxContext context, bool alreadyActive})>.failure(
        newOpRes.error!,
      );
    }
    final currentOpId = newOpRes.value!;

    txContext.enterActive(
      baseOpId: baseOpId,
      parentChangeId: parentChangeId,
      workingChangeId: workingChangeId,
      currentOpId: currentOpId.isEmpty ? baseOpId : currentOpId,
    );
    txContext.anchorWorkingChangeId = workingChangeId;
    txContext.pendingWorkerChangeIds.clear();

    return SyscallResult<({JjTxContext context, bool alreadyActive})>.success(
      (context: txContext, alreadyActive: false),
    );
  }

  /// Updates the description of the active isolated working change (`sys_tx_describe`) ([D-015]).
  Future<SyscallResult<Map<String, dynamic>>> txDescribeLocked({
    required String message,
  }) async {
    if (txContext.state != TxState.active) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'NO_ACTIVE_TRANSACTION',
          message:
              'Cannot describe change: no active isolated transaction (TxState != active).',
          recoverable: true,
          hint:
              'Call sys_tx_begin or edit a file in /workspace before calling sys_tx_describe.',
        ),
      );
    }

    final descRes = await cliRunner.describe(
      message: message,
      autoUpdateStale: true,
    );
    if (!descRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(descRes.error!);
    }

    final opRes = await cliRunner.readCurrentOpId();
    if (opRes.ok) {
      final opId = opRes.value!;
      txContext.updateSnapshot(currentOpId: opId.isEmpty ? null : opId);
    }

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'state': txContext.state.name,
      'workingChangeId': txContext.workingChangeId,
      'parentChangeId': txContext.parentChangeId,
      'currentOpId': txContext.currentOpId,
      'description': message,
    });
  }

  /// Builds a strictly non-destructive Stage 4 approval preview for `sys_tx_squash` ([D-015], [D-020], [D-309], RV-001).
  Future<ApprovalPreview?> buildSquashApprovalPreviewLocked(
    SyscallHookContext context,
  ) async {
    if (txContext.state != TxState.active) {
      return null;
    }

    final baseRev = txContext.parentChangeId ?? '@-';
    final diffRes = await cliRunner.run(<String>[
      'diff',
      '--git',
      '--from',
      baseRev,
      '--to',
      '@',
      '--ignore-working-copy',
    ]);
    final gitDiff = diffRes.ok ? (diffRes.value!.stdout as String) : '';

    final summaryRes = await cliRunner.diffSummary(
      fromRev: baseRev,
      toRev: '@',
      ignoreWorkingCopy: true,
    );
    final summaryText = summaryRes.ok ? summaryRes.value! : '';
    final changedFiles = JjCliRunner.parseDiffSummary(summaryText);

    final contentBlocks = <Map<String, dynamic>>[];
    const maxDetailedDiffFiles = 20;
    for (final entry in changedFiles.take(maxDetailedDiffFiles)) {
      final statusCode = entry['status'] ?? '';
      final rawPath = entry['path'] ?? '';
      if (rawPath.isEmpty) {
        continue;
      }
      final renamed = JjCliRunner.parseSummaryRename(rawPath);
      final oldRel = renamed.oldPath;
      final newRel = renamed.newPath;

      String? oldText;
      String? newText;

      if (statusCode == 'A') {
        oldText = null;
        newText = await cliRunner.readTextFileAtRevIgnoreWc('@', newRel);
        if (newText == null) {
          continue;
        }
      } else if (statusCode == 'D') {
        oldText = await cliRunner.readTextFileAtRevIgnoreWc(baseRev, oldRel);
        newText = '';
        if (oldText == null) {
          continue;
        }
      } else {
        oldText = await cliRunner.readTextFileAtRevIgnoreWc(baseRev, oldRel);
        newText = await cliRunner.readTextFileAtRevIgnoreWc('@', newRel);
        if (newText == null) {
          continue;
        }
      }

      final displayRel = newRel.isNotEmpty ? newRel : oldRel;
      final hostAbsForward =
          p.join(workspaceHostRoot, displayRel).replaceAll('\\', '/');
      contentBlocks.add(<String, dynamic>{
        'type': 'diff',
        'path': hostAbsForward,
        'oldText': oldText,
        'newText': newText,
      });
    }

    if (gitDiff.trim().isNotEmpty) {
      contentBlocks.add(<String, dynamic>{
        'type': 'content',
        'content': <String, dynamic>{
          'type': 'text',
          'text': gitDiff,
        },
      });
    }

    return ApprovalPreview(
      title: 'Squash working change into @- (${changedFiles.length} files)',
      kind: 'edit',
      content: contentBlocks,
      metadata: <String, dynamic>{
        'changedFiles': changedFiles,
        'gitDiff': gitDiff,
        'workingChangeId': txContext.workingChangeId,
        'parentChangeId': txContext.parentChangeId,
        'ignoredWorkingCopy': true,
      },
    );
  }

  /// Non-interactively squashes `@` into `@-` (`sys_tx_squash`) and resets to [TxState.readOnly] ([D-015], [D-309]).
  Future<SyscallResult<Map<String, dynamic>>> txSquashLocked({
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
        ),
      );
    }

    ensureAgentOsGitignoreSync(workspaceHostRoot);

    // Finalize working-copy snapshot prior to conflict/parent check and squash.
    final snapRes = await cliRunner.readCurrentOpId(
      ignoreWorkingCopy: false,
      autoUpdateStale: true,
    );
    if (!snapRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(snapRes.error!);
    }

    // Check whether @ is multi-parent or diverges from anchorWorkingChangeId; flatten if so ([D-309]).
    final metaRes = await cliRunner.run(<String>[
      'log',
      '--no-graph',
      '-r',
      '@',
      '--ignore-working-copy',
      '-T',
      r'change_id.short(12) ++ "\t" ++ parents.len() ++ "\n"',
    ]);
    if (metaRes.ok) {
      final parts = (metaRes.value!.stdout as String).trim().split('\t');
      final currentChangeId = parts.isNotEmpty ? parts[0].trim() : '';
      final parentCount =
          parts.length >= 2 ? (int.tryParse(parts[1].trim()) ?? 1) : 1;
      final anchorId = txContext.anchorWorkingChangeId;
      if (parentCount >= 2 ||
          (anchorId != null &&
              anchorId.isNotEmpty &&
              currentChangeId.isNotEmpty &&
              currentChangeId != anchorId)) {
        final flattenRes = await stackedOps.integrateIntoWorkingChangeLocked(
          sourceRev: '@',
        );
        if (!flattenRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(flattenRes.error!);
        }
      }
    }

    final trimmedMessage = message?.trim();
    final effectiveMessage =
        (trimmedMessage != null && trimmedMessage.isNotEmpty) ? message! : null;

    final squashRes = await cliRunner.squashPaths(
      message: effectiveMessage,
      useDestinationMessage: effectiveMessage == null,
      autoUpdateStale: true,
    );
    if (!squashRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(squashRes.error!);
    }

    final opRes = await cliRunner.readCurrentOpId();
    if (!opRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(opRes.error!);
    }
    final newOpId = opRes.value!;

    final newWorkingChangeId =
        (await cliRunner.readShortChangeId()) ?? txContext.workingChangeId;

    final previousBaseOpId = txContext.baseOpId;
    txContext.anchorWorkingChangeId = null;
    txContext.pendingWorkerChangeIds.clear();
    txContext.resetToReadOnly(
      currentOpId: newOpId.isEmpty ? null : newOpId,
      workingChangeId:
          (newWorkingChangeId == null || newWorkingChangeId.isEmpty)
              ? null
              : newWorkingChangeId,
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'state': txContext.state.name,
      'squashed': true,
      'jjOpId': newOpId,
      'workingChangeId': txContext.workingChangeId,
      'previousBaseOpId': previousBaseOpId,
      'usedMessage': effectiveMessage,
      'usedDestinationMessage': effectiveMessage == null,
    });
  }

  /// Restores the repository to a session-recorded checkpoint `op_id` (`sys_tx_rollback`) ([D-015]).
  Future<SyscallResult<Map<String, dynamic>>> txRollbackLocked({
    String? targetOpId,
  }) async {
    final resolution = resolveAllowedRollbackOpId(
      txContext,
      targetOpId: targetOpId,
    );
    if (!resolution.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(resolution.error!);
    }
    final resolvedOpId = resolution.value!;

    ensureAgentOsGitignoreSync(workspaceHostRoot);

    final restoreRes = await cliRunner.runWithAutoUpdateStale(<String>[
      'op',
      'restore',
      resolvedOpId,
    ]);
    if (!restoreRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(restoreRes.error!);
    }

    final opRes = await cliRunner.readCurrentOpId();
    if (!opRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(opRes.error!);
    }
    final newOpId = opRes.value!;

    final restoredChangeId = await cliRunner.readShortChangeId();

    txContext.anchorWorkingChangeId = null;
    txContext.pendingWorkerChangeIds.clear();
    txContext.resetToReadOnly(
      currentOpId: newOpId.isEmpty ? null : newOpId,
      workingChangeId: (restoredChangeId == null || restoredChangeId.isEmpty)
          ? null
          : restoredChangeId,
    );

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'state': txContext.state.name,
      'rolledBack': true,
      'restoredToOpId': resolvedOpId,
      'jjOpId': newOpId,
      'workingChangeId': txContext.workingChangeId,
    });
  }
}
