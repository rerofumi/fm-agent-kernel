import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

import '../jj/jj_driver.dart';
import '../jj/jj_repository_lock_registry.dart';
import '../jj/jj_workspace_ops.dart';
import '../jobs/background_job_store.dart';

/// Outcome returned by [GrowthRevertDriver.revert] ([D-913] §5.2).
class GrowthRevertResult {
  const GrowthRevertResult({
    required this.kind,
    required this.personaId,
    this.revertedChangeId,
    this.revertCommitChangeId,
    this.discardedJobId,
    this.discardedChangeId,
    this.commitDescription,
    this.reason,
  });

  /// Either `'commit_reverted'` or `'conflict_job_discarded'`.
  final String kind;

  /// Target persona extracted from `[growth:<personaId>]` (e.g. `implementer`, `shared`, `default`).
  final String personaId;

  /// Short `jj` change ID of the `[growth:*]` commit that was reverted.
  final String? revertedChangeId;

  /// Short `jj` change ID of the newly created revert commit.
  final String? revertCommitChangeId;

  /// Job ID of the discarded `conflict_pending` job (Case A).
  final String? discardedJobId;

  /// Abandoned conflicted change ID of the discarded job (Case A).
  final String? discardedChangeId;

  /// Commit description applied to the revert commit (Case B).
  final String? commitDescription;

  /// Optional caller-supplied reason.
  final String? reason;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'kind': kind,
        'personaId': personaId,
        if (revertedChangeId != null) 'revertedChangeId': revertedChangeId,
        if (revertCommitChangeId != null)
          'revertCommitChangeId': revertCommitChangeId,
        if (discardedJobId != null) 'discardedJobId': discardedJobId,
        if (discardedChangeId != null) 'discardedChangeId': discardedChangeId,
        if (commitDescription != null) 'commitDescription': commitDescription,
        if (reason != null) 'reason': reason,
      };
}

/// Safe non-destructive revert driver for `[growth:*]` commits and `conflict_pending` jobs ([D-913] §5.2).
///
/// Uses `jj 0.47.1` two-stage side-branch staging (`jj revert -r <target> --onto <base>`)
/// under the repository's shared [JjRepositoryLockRegistry] / [JjDriver] mutex:
/// - Rejects non-growth commits (including `[genesis:*]`) with `EPERM: NOT_A_GROWTH_COMMIT`.
/// - Never calls `jj op restore`, guaranteeing concurrent `ws-card-*` workspaces are never lost.
/// - Inspects First-Class Conflicts on the staged branch before touching main `@`; on conflict,
///   immediately runs `jj abandon <revChangeId>` and returns `ECONFLICT: GROWTH_REVERT_CONFLICT`.
class GrowthRevertDriver {
  GrowthRevertDriver({
    this.jjDriver,
    this.lockRegistry,
    this.jjExecutable = 'jj',
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  /// Revset used to query growth & genesis history without `glob:` (`TA-P4-03`).
  static const String growthAndGenesisRevset =
      'description(substring:"[growth:") | description(substring:"[genesis:")';

  static final RegExp _growthPersonaPattern = RegExp(
    r'\[growth:([a-zA-Z0-9_-]+)\]',
  );

  final JjDriver? jjDriver;
  final JjRepositoryLockRegistry? lockRegistry;
  final String jjExecutable;
  final DateTime Function() _clock;

  /// Reverts a `[growth:*]` commit by [changeId] or discards a `conflict_pending` job by [jobId].
  Future<SyscallResult<GrowthRevertResult>> revert({
    required String agentHomeDir,
    String? changeId,
    String? jobId,
    String? reason,
  }) async {
    final trimmedChange = changeId?.trim();
    final trimmedJob = jobId?.trim();
    final hasChange = trimmedChange != null && trimmedChange.isNotEmpty;
    final hasJob = trimmedJob != null && trimmedJob.isNotEmpty;

    if (!hasChange && !hasJob) {
      return const SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'growth_revert requires either "changeId" or "jobId".',
          recoverable: true,
        ),
      );
    }

    final driver = _resolveDriver(agentHomeDir);
    if (hasJob) {
      return driver.runSerialized(
        () => _discardConflictPendingJobLocked(
          agentHomeDir: agentHomeDir,
          jobId: trimmedJob,
          reason: reason,
          jjExe: driver.jjExecutable,
        ),
      );
    }

    if (trimmedChange!.startsWith('-')) {
      return const SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_REVISION',
          message: 'changeId must not start with "-".',
          recoverable: true,
        ),
      );
    }

    return driver.runSerialized(
      () => _revertGrowthCommitLocked(
        agentHomeDir: agentHomeDir,
        targetChangeId: trimmedChange,
        reason: reason,
        jjExe: driver.jjExecutable,
      ),
    );
  }

  /// Queries `[growth:*]` and `[genesis:*]` commits using `substring:` revsets (`TA-P4-03`).
  Future<SyscallResult<List<Map<String, dynamic>>>> listGrowthCommits(
    String agentHomeDir, {
    int limit = 50,
  }) async {
    final driver = _resolveDriver(agentHomeDir);
    return driver.runSerialized(() async {
      final res = await _runJj(
        driver.jjExecutable,
        <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '--limit',
          '$limit',
          '-r',
          growthAndGenesisRevset,
          '--ignore-working-copy',
          '-T',
          JjDriver.commitJsonTemplate,
        ],
        workingDirectory: agentHomeDir,
      );
      if (!res.ok) {
        return SyscallResult<List<Map<String, dynamic>>>.failure(res.error!);
      }
      return SyscallResult<List<Map<String, dynamic>>>.success(
        _parseJsonLines(res.value!.stdout as String),
      );
    });
  }

  JjDriver _resolveDriver(String agentHomeDir) {
    if (jjDriver != null) {
      return jjDriver!;
    }
    return JjDriver.forWorkspace(
      agentHomeDir,
      lockRegistry: lockRegistry,
      jjExecutable: jjExecutable,
    );
  }

  Future<SyscallResult<GrowthRevertResult>> _discardConflictPendingJobLocked({
    required String agentHomeDir,
    required String jobId,
    required String? reason,
    required String jjExe,
  }) async {
    final jobStore = BackgroundJobStore(agentHomeDir: agentHomeDir);
    final loadRes = await jobStore.load(jobId);
    if (!loadRes.ok) {
      return SyscallResult<GrowthRevertResult>.failure(loadRes.error!);
    }

    final job = loadRes.value!;
    if (job.status != BackgroundJobStatus.conflictPending) {
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'JOB_NOT_CONFLICT_PENDING',
          message:
              'Job "$jobId" has status "${job.status.wireValue}"; only conflict_pending jobs can be discarded.',
          recoverable: true,
        ),
      );
    }

    final conflictedChangeId = job.result.conflictedChangeId?.trim();
    if (conflictedChangeId != null && conflictedChangeId.isNotEmpty) {
      final checkRes = await _runJj(
        jjExe,
        <String>[
          '--no-pager',
          'log',
          '--no-graph',
          '-r',
          conflictedChangeId,
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
        workingDirectory: agentHomeDir,
      );
      if (checkRes.ok && (checkRes.value!.stdout as String).trim().isNotEmpty) {
        final abandonRes = await _runJj(
          jjExe,
          <String>['--no-pager', 'abandon', conflictedChangeId],
          workingDirectory: agentHomeDir,
        );
        if (!abandonRes.ok) {
          return SyscallResult<GrowthRevertResult>.failure(abandonRes.error!);
        }
      }
    }

    final nowUtc = _clock().toUtc().toIso8601String();
    await jobStore.save(
      job.copyWith(
        status: BackgroundJobStatus.cancelled,
        updatedAtUtc: nowUtc,
      ),
    );

    return SyscallResult<GrowthRevertResult>.success(
      GrowthRevertResult(
        kind: 'conflict_job_discarded',
        personaId: job.personaId,
        discardedJobId: job.jobId,
        discardedChangeId:
            (conflictedChangeId == null || conflictedChangeId.isEmpty)
                ? null
                : conflictedChangeId,
        reason: reason?.trim().isEmpty == true ? null : reason?.trim(),
      ),
    );
  }

  Future<SyscallResult<GrowthRevertResult>> _revertGrowthCommitLocked({
    required String agentHomeDir,
    required String targetChangeId,
    required String? reason,
    required String jjExe,
  }) async {
    // 1. Verify target change exists and carries `[growth:` prefix.
    final targetRes = await _runJj(
      jjExe,
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        targetChangeId,
        '--ignore-working-copy',
        '-T',
        JjDriver.commitJsonTemplate,
      ],
      workingDirectory: agentHomeDir,
    );
    if (!targetRes.ok) {
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CHANGE_NOT_FOUND',
          message:
              'Growth commit "$targetChangeId" was not found: ${targetRes.error!.message}',
          recoverable: true,
        ),
      );
    }

    final targetRows = _parseJsonLines(targetRes.value!.stdout as String);
    if (targetRows.isEmpty) {
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CHANGE_NOT_FOUND',
          message: 'Growth commit "$targetChangeId" matched 0 revisions.',
          recoverable: true,
        ),
      );
    }
    if (targetRows.length > 1) {
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'AMBIGUOUS_REVISION',
          message:
              'Revision "$targetChangeId" matched ${targetRows.length} commits; specify a unique change ID.',
          recoverable: true,
        ),
      );
    }

    final targetRow = targetRows.first;
    final resolvedTargetId = (targetRow['change_id'] as String?)?.trim() ?? '';
    final targetDescription = (targetRow['description'] as String?) ?? '';
    if (!targetDescription.contains('[growth:')) {
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'NOT_A_GROWTH_COMMIT',
          message:
              'Commit "$resolvedTargetId" is not a [growth:*] commit and cannot be reverted via growth_revert.',
          recoverable: false,
        ),
      );
    }

    final personaMatch = _growthPersonaPattern.firstMatch(targetDescription);
    final personaId = personaMatch?.group(1) ?? 'default';
    final summaryLine = _extractSummary(targetDescription);

    // 2. Snapshot main `@` (without --ignore-working-copy) and determine baseChangeId (`@-`).
    final wcRes = await _runJj(
      jjExe,
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        '@',
        '-T',
        JjDriver.commitJsonTemplate,
      ],
      workingDirectory: agentHomeDir,
    );
    if (!wcRes.ok) {
      return SyscallResult<GrowthRevertResult>.failure(wcRes.error!);
    }
    final wcRows = _parseJsonLines(wcRes.value!.stdout as String);
    if (wcRows.isEmpty) {
      return const SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EMPTY_STATUS',
          message: 'jj log -r @ returned no commit metadata.',
          recoverable: false,
        ),
      );
    }
    final wcChangeId = (wcRows.first['change_id'] as String?)?.trim() ?? '';

    final parentRes = await _runJj(
      jjExe,
      const <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        '@- & ~root()',
        '--ignore-working-copy',
        '-T',
        r'change_id.short(12) ++ "\n"',
      ],
      workingDirectory: agentHomeDir,
    );
    final parentIds = parentRes.ok
        ? _parseNonEmptyLines(parentRes.value!.stdout as String)
        : const <String>[];
    final baseChangeId =
        parentIds.isNotEmpty ? parentIds.first : wcChangeId;

    final beforeChildrenRes = await _runJj(
      jjExe,
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        'children($baseChangeId)',
        '--ignore-working-copy',
        '-T',
        r'change_id.short(12) ++ "\n"',
      ],
      workingDirectory: agentHomeDir,
    );
    final beforeChildren = beforeChildrenRes.ok
        ? _parseNonEmptyLines(beforeChildrenRes.value!.stdout as String).toSet()
        : <String>{};

    // 3. Stage 1: Side-branch staging via `jj revert -r <target> --onto <base>`.
    final revertProc = await _runJj(
      jjExe,
      <String>[
        '--no-pager',
        'revert',
        '-r',
        resolvedTargetId,
        '--onto',
        baseChangeId,
      ],
      workingDirectory: agentHomeDir,
    );
    if (!revertProc.ok) {
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_REVERT_FAILED',
          message:
              'jj revert -r $resolvedTargetId --onto $baseChangeId failed: ${revertProc.error!.message}',
          recoverable: false,
        ),
      );
    }

    final afterChildrenRes = await _runJj(
      jjExe,
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        'children($baseChangeId)',
        '--ignore-working-copy',
        '-T',
        r'change_id.short(12) ++ "\n"',
      ],
      workingDirectory: agentHomeDir,
    );
    if (!afterChildrenRes.ok) {
      return SyscallResult<GrowthRevertResult>.failure(afterChildrenRes.error!);
    }
    final afterChildren =
        _parseNonEmptyLines(afterChildrenRes.value!.stdout as String).toSet();
    final newChildren = afterChildren.difference(beforeChildren)
      ..remove(wcChangeId);
    if (newChildren.length != 1) {
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_REVERT_STAGING_NOT_FOUND',
          message:
              'Expected 1 staged revert change on "$baseChangeId", found ${newChildren.length}.',
          recoverable: false,
        ),
      );
    }
    final revChangeId = newChildren.single;

    // 4. Stage 2: Non-destructive First-Class Conflict check on staged change.
    final stageConflictRes = await _inspectConflicts(
      jjExe,
      agentHomeDir: agentHomeDir,
      rev: revChangeId,
    );
    if (!stageConflictRes.ok) {
      await _runJj(
        jjExe,
        <String>['--no-pager', 'abandon', revChangeId],
        workingDirectory: agentHomeDir,
      );
      return SyscallResult<GrowthRevertResult>.failure(stageConflictRes.error!);
    }
    final stageConflict = stageConflictRes.value!;
    if (stageConflict.hasConflicts) {
      await _runJj(
        jjExe,
        <String>['--no-pager', 'abandon', revChangeId],
        workingDirectory: agentHomeDir,
      );
      return SyscallResult<GrowthRevertResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'GROWTH_REVERT_CONFLICT',
          message:
              'Reverting growth commit "$resolvedTargetId" conflicts with subsequent changes; staged revert abandoned without modifying main @.',
          recoverable: true,
          hint:
              'Revert later growth patches modifying the same files first, then retry.',
          details: <String, dynamic>{
            'targetChangeId': resolvedTargetId,
            'conflictedFiles': stageConflict.files,
          },
        ),
      );
    }

    // 5. Describe staged revert commit and rebase main `@` onto it.
    final revertDescription =
        '[growth:$personaId] revert: $summaryLine (reverted: $resolvedTargetId)';
    final descRes = await _runJj(
      jjExe,
      <String>[
        '--no-pager',
        'describe',
        '-r',
        revChangeId,
        '-m',
        revertDescription,
      ],
      workingDirectory: agentHomeDir,
    );
    if (!descRes.ok) {
      await _runJj(
        jjExe,
        <String>['--no-pager', 'abandon', revChangeId],
        workingDirectory: agentHomeDir,
      );
      return SyscallResult<GrowthRevertResult>.failure(descRes.error!);
    }

    if (wcChangeId.isNotEmpty && wcChangeId != revChangeId) {
      final rebaseRes = await _runJj(
        jjExe,
        <String>[
          '--no-pager',
          'rebase',
          '-s',
          wcChangeId,
          '-d',
          revChangeId,
        ],
        workingDirectory: agentHomeDir,
      );
      if (!rebaseRes.ok) {
        await _runJj(
          jjExe,
          <String>['--no-pager', 'abandon', revChangeId],
          workingDirectory: agentHomeDir,
        );
        return SyscallResult<GrowthRevertResult>.failure(rebaseRes.error!);
      }

      // Verify rebasing main `@` introduced no conflict with uncommitted files.
      final wcConflictRes = await _inspectConflicts(
        jjExe,
        agentHomeDir: agentHomeDir,
        rev: wcChangeId,
      );
      if (!wcConflictRes.ok || wcConflictRes.value!.hasConflicts) {
        final conflictedFiles = wcConflictRes.ok
            ? wcConflictRes.value!.files
            : const <String>[];
        await _runJj(
          jjExe,
          <String>[
            '--no-pager',
            'rebase',
            '-s',
            wcChangeId,
            '-d',
            baseChangeId,
          ],
          workingDirectory: agentHomeDir,
        );
        await _runJj(
          jjExe,
          <String>['--no-pager', 'abandon', revChangeId],
          workingDirectory: agentHomeDir,
        );
        await _runJj(
          jjExe,
          const <String>['--no-pager', 'workspace', 'update-stale'],
          workingDirectory: agentHomeDir,
        );
        return SyscallResult<GrowthRevertResult>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'GROWTH_REVERT_CONFLICT',
            message:
                'Reverting growth commit "$resolvedTargetId" conflicts with uncommitted edits on main @; main @ was restored intact.',
            recoverable: true,
            hint:
                'Commit or revert conflicting local changes on the same skill file first, then retry.',
            details: <String, dynamic>{
              'targetChangeId': resolvedTargetId,
              'conflictedFiles': conflictedFiles,
            },
          ),
        );
      }
    }

    final updateRes = await _runJj(
      jjExe,
      const <String>['--no-pager', 'workspace', 'update-stale'],
      workingDirectory: agentHomeDir,
    );
    if (!updateRes.ok) {
      return SyscallResult<GrowthRevertResult>.failure(updateRes.error!);
    }

    return SyscallResult<GrowthRevertResult>.success(
      GrowthRevertResult(
        kind: 'commit_reverted',
        personaId: personaId,
        revertedChangeId: resolvedTargetId,
        revertCommitChangeId: revChangeId,
        commitDescription: revertDescription,
        reason: reason?.trim().isEmpty == true ? null : reason?.trim(),
      ),
    );
  }

  Future<SyscallResult<({bool hasConflicts, List<String> files})>>
      _inspectConflicts(
    String jjExe, {
    required String agentHomeDir,
    required String rev,
  }) async {
    final res = await _runJj(
      jjExe,
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        rev,
        '--ignore-working-copy',
        '-T',
        JjWorkspaceOps.conflictsJsonTemplate,
      ],
      workingDirectory: agentHomeDir,
    );
    if (!res.ok) {
      return SyscallResult<({bool hasConflicts, List<String> files})>.failure(
        res.error!,
      );
    }
    final rows = _parseJsonLines(res.value!.stdout as String);
    if (rows.isEmpty) {
      return const SyscallResult<
          ({bool hasConflicts, List<String> files})>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'CHANGE_NOT_FOUND',
          message: 'Conflict inspection returned 0 rows.',
          recoverable: false,
        ),
      );
    }
    final row = rows.first;
    final hasConflicts = row['conflict'] == true;
    final rawFiles =
        row['files'] is List ? row['files'] as List<dynamic> : const <dynamic>[];
    final files = rawFiles
        .whereType<String>()
        .map((f) => f.replaceAll('\\', '/').trim())
        .where((f) => f.isNotEmpty)
        .toList(growable: false);
    return SyscallResult<({bool hasConflicts, List<String> files})>.success(
      (hasConflicts: hasConflicts, files: files),
    );
  }

  static Future<SyscallResult<ProcessResult>> _runJj(
    String jjExe,
    List<String> args, {
    required String workingDirectory,
  }) async {
    try {
      final res = await Process.run(
        jjExe,
        args,
        workingDirectory: workingDirectory,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
        stdoutEncoding: const Utf8Codec(allowMalformed: true),
        stderrEncoding: const Utf8Codec(allowMalformed: true),
      );
      if (res.exitCode != 0) {
        return SyscallResult<ProcessResult>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_COMMAND_FAILED',
            message:
                'jj ${args.join(' ')} failed (exit=${res.exitCode}): ${(res.stderr as String).trim()}',
            recoverable: false,
          ),
        );
      }
      return SyscallResult<ProcessResult>.success(res);
    } on ProcessException catch (e) {
      return SyscallResult<ProcessResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_EXECUTABLE_ERROR',
          message: 'Failed to execute "$jjExe": ${e.message}',
          recoverable: false,
        ),
      );
    }
  }

  static String _extractSummary(String rawDescription) {
    final firstLine = const LineSplitter()
        .convert(rawDescription.replaceAll('\r\n', '\n'))
        .map((l) => l.trim())
        .firstWhere((l) => l.isNotEmpty, orElse: () => 'growth change');
    final stripped =
        firstLine.replaceFirst(RegExp(r'^\[growth:[a-zA-Z0-9_-]+\]\s*'), '');
    final clean = stripped.isEmpty ? firstLine : stripped;
    return clean.length > 120 ? clean.substring(0, 120) : clean;
  }

  static List<Map<String, dynamic>> _parseJsonLines(String raw) {
    final out = <Map<String, dynamic>>[];
    for (final line in const LineSplitter().convert(raw)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final decoded = jsonDecode(trimmed);
      if (decoded is Map<String, dynamic>) {
        out.add(decoded);
      }
    }
    return out;
  }

  static List<String> _parseNonEmptyLines(String raw) {
    return const LineSplitter()
        .convert(raw)
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList(growable: false);
  }
}
