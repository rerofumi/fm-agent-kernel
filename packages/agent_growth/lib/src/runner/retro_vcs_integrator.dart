import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../drivers/skill_mutation_driver.dart';
import '../growth_job_models.dart';
import 'retrospective_runner.dart';
import 'skill_stats_conflict_resolver.dart';

/// Outcome of staging and integrating retrospective mutations onto Bot Home mainline ([D-1919]).
class RetroVcsIntegrationOutcome {
  const RetroVcsIntegrationOutcome({
    required this.result,
    this.retroChangeId,
    this.keepRetroChange = false,
  });

  final RetrospectiveRunResult result;
  final String? retroChangeId;
  final bool keepRetroChange;
}

/// Manages isolated `ws-retro-*` Jujutsu workspace allocation, 2-stage
/// non-destructive `jj rebase` conflict inspection & mainline integration,
/// and guaranteed workspace cleanup for [RetrospectiveRunner] ([D-811], [D-814], [D-1919]).
class RetroVcsIntegrator {
  const RetroVcsIntegrator({
    required this.jjCliRunner,
  });

  final JjCliRunner jjCliRunner;

  /// Phase 1: Allocates an isolated `ws-retro-<jobId>` workspace branched from
  /// the immutable mainline committed head under [repoMutex].
  Future<SyscallResult<String>> allocateRetroWorkspace({
    required String agentHomeDir,
    required String wsName,
    required String wsRoot,
    required AsyncMutex repoMutex,
  }) {
    return repoMutex.synchronized(() async {
      final baseRev = await _resolveMainlineBaseRevLocked(agentHomeDir);
      if (!baseRev.ok) {
        return SyscallResult<String>.failure(baseRev.error!);
      }

      // Ensure `.agent_os/ws` parent directory exists before `jj workspace add` ([PT-02]).
      final wsParent = Directory(p.dirname(wsRoot));
      await wsParent.create(recursive: true);

      // Clean any stale directory at wsRoot before creating.
      final wsDir = Directory(wsRoot);
      if (wsDir.existsSync()) {
        await deleteDirectoryWithRetry(wsDir);
      }

      final addRes = await _runJj(
        <String>[
          '--no-pager',
          ...JjWorkspaceOps.buildWorkspaceAddArgs(
            workspaceRoot: wsRoot,
            workspaceName: wsName,
            baseChangeId: baseRev.value!,
            description: 'agent-os: $wsName',
          ),
        ],
        workingDirectory: agentHomeDir,
      );
      if (!addRes.ok) {
        return SyscallResult<String>.failure(addRes.error!);
      }

      final idRes = await _readCommitInfoLocked(
        workingDirectory: wsRoot,
        rev: '@',
        ignoreWorkingCopy: true,
      );
      if (!idRes.ok) {
        return SyscallResult<String>.failure(idRes.error!);
      }
      return SyscallResult<String>.success(
        idRes.value!['change_id'] as String,
      );
    });
  }

  /// Phase 3: Describes retrospective mutations in `ws-retro-*`, rebases onto
  /// mainline inside `ws-retro-*` first, inspects conflicts non-destructively,
  /// and either advances mainline cleanly or preserves `conflict_pending`.
  Future<RetroVcsIntegrationOutcome> integrateRetroChanges({
    required String agentHomeDir,
    required String personaId,
    required String wsRoot,
    required BackgroundJobRecord job,
    required SkillMutationDriver mutationDriver,
    required AsyncMutex repoMutex,
  }) {
    return repoMutex.synchronized(() async {
      final primaryAction = mutationDriver.mutations.first.action;
      final targetSummary = mutationDriver.mutatedSkillNames.isNotEmpty
          ? mutationDriver.mutatedSkillNames.join(', ')
          : (mutationDriver.memoryConsolidated ? 'MEMORY.md' : 'journal');
      final commitDescription =
          '[growth:$personaId] $primaryAction: $targetSummary '
          '(origin: ${GrowthJobRecordCodec.originSessionIdOf(job)}, job: ${job.jobId})';

      // Describe snapshots ws-retro-<jobId>'s working-copy file mutations into R_retro.
      final descRes = await _runJj(
        <String>['--no-pager', 'describe', '-m', commitDescription],
        workingDirectory: wsRoot,
      );
      if (!descRes.ok) {
        return RetroVcsIntegrationOutcome(
          result: RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: descRes.error!.message,
          ),
        );
      }

      final retroInfoRes = await _readCommitInfoLocked(
        workingDirectory: wsRoot,
        rev: '@',
        ignoreWorkingCopy: true,
      );
      if (!retroInfoRes.ok) {
        return RetroVcsIntegrationOutcome(
          result: RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: retroInfoRes.error!.message,
          ),
        );
      }
      final retroInfo = retroInfoRes.value!;
      final retroChangeId = retroInfo['change_id'] as String;
      final retroCommitId = retroInfo['commit_id'] as String;
      final retroIsEmpty = retroInfo['empty'] == true;
      if (retroIsEmpty) {
        return RetroVcsIntegrationOutcome(
          retroChangeId: retroChangeId,
          result: RetrospectiveRunResult(
            status: BackgroundJobStatus.noop,
            action: 'noop',
            noopReason: 'Retrospective workspace produced an empty diff.',
          ),
        );
      }

      final retroBaseRes = await _readCommitInfoLocked(
        workingDirectory: wsRoot,
        rev: '@- & ~root()',
        ignoreWorkingCopy: true,
      );
      final retroBaseCommitId =
          retroBaseRes.ok ? (retroBaseRes.value!['commit_id'] as String?) : null;

      // Snapshot mainline @ so any concurrent human edits are captured before rebase preflight.
      final mainInfoRes = await _readCommitInfoLocked(
        workingDirectory: agentHomeDir,
        rev: '@',
        ignoreWorkingCopy: false,
      );
      if (!mainInfoRes.ok) {
        return RetroVcsIntegrationOutcome(
          retroChangeId: retroChangeId,
          result: RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: mainInfoRes.error!.message,
          ),
        );
      }
      final mainInfo = mainInfoRes.value!;
      final mainChangeId = mainInfo['change_id'] as String;
      final mainCommitId = mainInfo['commit_id'] as String;
      final mainIsEmpty = mainInfo['empty'] == true;

      String targetParentRev;
      String targetParentCommitId;
      if (mainIsEmpty) {
        final parentRes = await _readCommitInfoLocked(
          workingDirectory: agentHomeDir,
          rev: '@-',
          ignoreWorkingCopy: true,
        );
        targetParentRev = parentRes.ok
            ? (parentRes.value!['commit_id'] as String)
            : mainChangeId;
        targetParentCommitId = parentRes.ok
            ? (parentRes.value!['commit_id'] as String)
            : mainCommitId;
      } else {
        targetParentRev = mainChangeId;
        targetParentCommitId = mainCommitId;
      }

      // Rebase R_retro inside ws-retro ONLY (never touches mainline @ yet).
      final rebaseRetroRes = await _runJj(
        <String>[
          '--no-pager',
          'rebase',
          '-r',
          retroChangeId,
          '-d',
          targetParentRev,
        ],
        workingDirectory: wsRoot,
      );
      if (!rebaseRetroRes.ok) {
        return RetroVcsIntegrationOutcome(
          retroChangeId: retroChangeId,
          result: RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: rebaseRetroRes.error!.message,
          ),
        );
      }

      // Non-destructively inspect conflicts on R_retro ([D-814]).
      final conflictRes = await _inspectConflictsLocked(
        workingDirectory: wsRoot,
        rev: retroChangeId,
      );
      if (!conflictRes.ok) {
        return RetroVcsIntegrationOutcome(
          retroChangeId: retroChangeId,
          result: RetrospectiveRunResult(
            status: BackgroundJobStatus.failed,
            errorMessage: conflictRes.error!.message,
          ),
        );
      }
      final conflictInfo = conflictRes.value!;
      if (conflictInfo.hasConflicts) {
        final resolvedStatsConflict =
            await _tryResolveStatsOnlyConflictsLocked(
          wsRoot: wsRoot,
          retroChangeId: retroChangeId,
          retroBaseCommitId: retroBaseCommitId,
          targetParentCommitId: targetParentCommitId,
          retroCommitId: retroCommitId,
          conflictedFiles: conflictInfo.files,
        );
        if (!resolvedStatsConflict) {
          // Preserve R_retro without touching mainline @.
          return RetroVcsIntegrationOutcome(
            retroChangeId: retroChangeId,
            keepRetroChange: true,
            result: RetrospectiveRunResult(
              status: BackgroundJobStatus.conflictPending,
              action: primaryAction,
              mutatedSkills: mutationDriver.mutatedSkillNames,
              journalAppended: mutationDriver.journalAppended,
              conflictedChangeId: conflictInfo.changeId,
              conflictedCommitId: conflictInfo.commitId,
              conflictedFiles: conflictInfo.files,
              errorMessage:
                  'CONFLICT_PENDING: Concurrent edit detected on mainline; '
                  'preserved in change ${conflictInfo.changeId} without modifying mainline working copy.',
            ),
          );
        }
      }

      // Clean rebase -> advance mainline onto R_retro.
      if (mainIsEmpty) {
        final advanceRes = await _runJj(
          <String>[
            '--no-pager',
            'rebase',
            '-s',
            mainChangeId,
            '-d',
            retroChangeId,
          ],
          workingDirectory: agentHomeDir,
        );
        if (!advanceRes.ok) {
          return RetroVcsIntegrationOutcome(
            retroChangeId: retroChangeId,
            result: RetrospectiveRunResult(
              status: BackgroundJobStatus.failed,
              errorMessage: advanceRes.error!.message,
            ),
          );
        }
        await _runJj(
          const <String>['--no-pager', 'workspace', 'update-stale'],
          workingDirectory: agentHomeDir,
        );
      } else {
        final newRes = await _runJj(
          <String>[
            '--no-pager',
            'new',
            retroChangeId,
            '-m',
            'agent-os: working change',
          ],
          workingDirectory: agentHomeDir,
        );
        if (!newRes.ok) {
          return RetroVcsIntegrationOutcome(
            retroChangeId: retroChangeId,
            result: RetrospectiveRunResult(
              status: BackgroundJobStatus.failed,
              errorMessage: newRes.error!.message,
            ),
          );
        }
      }

      final learnedManifests = _loadLearnedSkillManifests(
        agentHomeDir: agentHomeDir,
        personaId: personaId,
        skillNames: mutationDriver.mutatedSkillNames,
      );

      return RetroVcsIntegrationOutcome(
        retroChangeId: retroChangeId,
        keepRetroChange: true,
        result: RetrospectiveRunResult(
          status: BackgroundJobStatus.completed,
          action: primaryAction,
          mutatedSkills: mutationDriver.mutatedSkillNames,
          journalAppended: mutationDriver.journalAppended,
          integratedChangeId: retroChangeId,
          learnedSkillManifests: learnedManifests,
        ),
      );
    });
  }

  /// Guaranteed `ws-retro-<jobId>` cleanup executed in `finally` on all paths ([D-811] §4.1).
  Future<void> cleanupRetroWorkspace({
    required String agentHomeDir,
    required String wsName,
    required String wsRoot,
    required bool workspaceCreated,
    required bool keepRetroChange,
    String? retroChangeId,
    required AsyncMutex repoMutex,
  }) async {
    if (workspaceCreated) {
      await repoMutex.synchronized(() async {
        await _runJj(
          <String>['--no-pager', 'workspace', 'forget', wsName],
          workingDirectory: agentHomeDir,
        );
        if (!keepRetroChange && retroChangeId != null) {
          await _runJj(
            <String>['--no-pager', 'abandon', retroChangeId],
            workingDirectory: agentHomeDir,
          );
        }
      });
    }
    final wsDir = Directory(wsRoot);
    if (wsDir.existsSync()) {
      await deleteDirectoryWithRetry(wsDir);
    }
  }

  List<SkillManifest> _loadLearnedSkillManifests({
    required String agentHomeDir,
    required String personaId,
    required List<String> skillNames,
  }) {
    if (skillNames.isEmpty) {
      return const <SkillManifest>[];
    }
    final roots = ExecutionRoots(
      targetWorkspaceDir: agentHomeDir,
      agentHomeDir: agentHomeDir,
      personaId: personaId,
      personaDir: personaId == 'default'
          ? agentHomeDir
          : p.normalize(p.join(agentHomeDir, 'profiles', personaId)),
      isTargetDerivedFromAgentHome: true,
    );
    final registry = SkillDirectoryLoader().loadForExecutionRoots(
      executionRoots: roots,
      captureSnapshot: true,
    );
    final out = <SkillManifest>[];
    for (final name in skillNames) {
      final manifest = registry.lookup(name);
      if (manifest != null) {
        out.add(manifest);
      }
    }
    return out;
  }

  Future<SyscallResult<String>> _resolveMainlineBaseRevLocked(
    String agentHomeDir,
  ) async {
    final parentInfo = await _readCommitInfoLocked(
      workingDirectory: agentHomeDir,
      rev: '@- & ~root()',
      ignoreWorkingCopy: true,
    );
    if (parentInfo.ok) {
      return SyscallResult<String>.success(
        parentInfo.value!['commit_id'] as String,
      );
    }
    final atInfo = await _readCommitInfoLocked(
      workingDirectory: agentHomeDir,
      rev: '@',
      ignoreWorkingCopy: false,
    );
    if (!atInfo.ok) {
      return SyscallResult<String>.failure(atInfo.error!);
    }
    return SyscallResult<String>.success(
      atInfo.value!['change_id'] as String,
    );
  }

  Future<SyscallResult<Map<String, dynamic>>> _readCommitInfoLocked({
    required String workingDirectory,
    required String rev,
    required bool ignoreWorkingCopy,
  }) async {
    final res = await _runJj(
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '-r',
        rev,
        if (ignoreWorkingCopy) '--ignore-working-copy',
        '-T',
        JjDriver.commitJsonTemplate,
      ],
      workingDirectory: workingDirectory,
    );
    if (!res.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(res.error!);
    }
    final lines = const LineSplitter()
        .convert(res.value!)
        .where((l) => l.trim().isNotEmpty)
        .toList(growable: false);
    if (lines.isEmpty) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_REV_NOT_FOUND',
          message: 'Revision "$rev" not found in "$workingDirectory".',
          recoverable: false,
        ),
      );
    }
    try {
      final decoded = jsonDecode(lines.first);
      if (decoded is Map<String, dynamic>) {
        return SyscallResult<Map<String, dynamic>>.success(decoded);
      }
    } on FormatException catch (e) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_JSON_PARSE_FAILED',
          message: 'Failed to parse jj log output: ${e.message}',
          recoverable: false,
        ),
      );
    }
    return const SyscallResult<Map<String, dynamic>>.failure(
      SyscallError(
        code: SyscallErrorCode.eio,
        reason: 'JJ_JSON_PARSE_FAILED',
        message: 'Unexpected non-object JSON from jj log.',
        recoverable: false,
      ),
    );
  }

  Future<SyscallResult<_RetroConflictInspection>> _inspectConflictsLocked({
    required String workingDirectory,
    required String rev,
  }) async {
    final res = await _runJj(
      <String>[
        '--no-pager',
        'log',
        '--no-graph',
        '--ignore-working-copy',
        '-r',
        rev,
        '-T',
        JjWorkspaceOps.conflictsJsonTemplate,
      ],
      workingDirectory: workingDirectory,
    );
    if (!res.ok) {
      return SyscallResult<_RetroConflictInspection>.failure(res.error!);
    }
    final lines = const LineSplitter()
        .convert(res.value!)
        .where((l) => l.trim().isNotEmpty)
        .toList(growable: false);
    if (lines.isEmpty) {
      return SyscallResult<_RetroConflictInspection>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'JJ_REV_NOT_FOUND',
          message: 'Revision "$rev" not found during conflict inspection.',
          recoverable: false,
        ),
      );
    }
    final decoded = jsonDecode(lines.first) as Map<String, dynamic>;
    final rawFiles = (decoded['files'] as List?) ?? const <dynamic>[];
    final files = rawFiles
        .whereType<String>()
        .map((s) => s.replaceAll(r'\', '/').trim())
        .where((s) => s.isNotEmpty)
        .toList(growable: false);
    return SyscallResult<_RetroConflictInspection>.success(
      _RetroConflictInspection(
        changeId: (decoded['change_id'] as String?) ?? rev,
        commitId: (decoded['commit_id'] as String?) ?? '',
        hasConflicts: decoded['conflict'] == true,
        files: files,
      ),
    );
  }

  /// Attempts to auto-resolve conflicts when every conflicted file is a
  /// `SKILL.md` whose only conflicting divergence is in frontmatter `stats:`.
  ///
  /// Returns `true` only after all files are merged, written to [wsRoot],
  /// snapshotted into [retroChangeId], and verified conflict-free by `jj`.
  Future<bool> _tryResolveStatsOnlyConflictsLocked({
    required String wsRoot,
    required String retroChangeId,
    required String? retroBaseCommitId,
    required String targetParentCommitId,
    required String retroCommitId,
    required List<String> conflictedFiles,
  }) async {
    if (retroBaseCommitId == null ||
        retroBaseCommitId.isEmpty ||
        conflictedFiles.isEmpty) {
      return false;
    }

    final resolvedContents = <String, String>{};
    for (final relPath in conflictedFiles) {
      if (!SkillStatsConflictResolver.isSkillMarkdownPath(relPath)) {
        return false;
      }

      final baseRes = await _readFileAtCommitLocked(
        workingDirectory: wsRoot,
        commitId: retroBaseCommitId,
        relPath: relPath,
      );
      if (!baseRes.ok) {
        return false;
      }
      final mainRes = await _readFileAtCommitLocked(
        workingDirectory: wsRoot,
        commitId: targetParentCommitId,
        relPath: relPath,
      );
      if (!mainRes.ok) {
        return false;
      }
      final retroRes = await _readFileAtCommitLocked(
        workingDirectory: wsRoot,
        commitId: retroCommitId,
        relPath: relPath,
      );
      if (!retroRes.ok) {
        return false;
      }

      final mergeRes = SkillStatsConflictResolver.tryMergeThreeWay(
        baseContent: baseRes.value!,
        mainlineContent: mainRes.value!,
        retroContent: retroRes.value!,
      );
      if (!mergeRes.resolved || mergeRes.mergedContent == null) {
        return false;
      }
      resolvedContents[relPath] = mergeRes.mergedContent!;
    }

    for (final entry in resolvedContents.entries) {
      final hostPath = p.joinAll(<String>[
        wsRoot,
        ...entry.key.split('/'),
      ]);
      try {
        await AtomicFileWriter.writeStringAtomic(hostPath, entry.value);
      } on Object {
        return false;
      }
    }

    // Snapshot ws-retro's resolved working copy into retroChangeId.
    final snapRes = await _runJj(
      const <String>['--no-pager', 'status'],
      workingDirectory: wsRoot,
    );
    if (!snapRes.ok) {
      return false;
    }

    final recheckRes = await _inspectConflictsLocked(
      workingDirectory: wsRoot,
      rev: retroChangeId,
    );
    return recheckRes.ok && !recheckRes.value!.hasConflicts;
  }

  Future<SyscallResult<String>> _readFileAtCommitLocked({
    required String workingDirectory,
    required String commitId,
    required String relPath,
  }) {
    return _runJj(
      <String>[
        '--no-pager',
        'file',
        'show',
        '-r',
        commitId,
        '--ignore-working-copy',
        'root:${jsonEncode(relPath)}',
      ],
      workingDirectory: workingDirectory,
    );
  }

  Future<SyscallResult<String>> _runJj(
    List<String> args, {
    required String workingDirectory,
  }) async {
    final res = await jjCliRunner.run(
      args,
      workingDirectory: workingDirectory,
    );
    if (!res.ok) {
      return SyscallResult<String>.failure(res.error!);
    }
    return SyscallResult<String>.success(res.value!.stdout as String);
  }

  static Future<void> deleteDirectoryWithRetry(Directory dir) async {
    for (var attempt = 0; attempt < 5; attempt++) {
      if (!dir.existsSync()) {
        return;
      }
      try {
        await dir.delete(recursive: true);
        return;
      } on FileSystemException {
        await Future<void>.delayed(Duration(milliseconds: 40 * (attempt + 1)));
      }
    }
  }
}

class _RetroConflictInspection {
  const _RetroConflictInspection({
    required this.changeId,
    required this.commitId,
    required this.hasConflicts,
    required this.files,
  });

  final String changeId;
  final String commitId;
  final bool hasConflicts;
  final List<String> files;
}
