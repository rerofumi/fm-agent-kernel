import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:path/path.dart' as p;

import '../common/workspace_scoped_registry.dart';

/// Recovers unfinished (`running` / `pending`) persistent retrospective jobs on
/// daemon startup, preventing double-integration and cleaning stale `ws-retro-*`
/// workspaces ([D-808] §1.4, [D-1919]).
class RetroJobRecoveryService {
  RetroJobRecoveryService({
    required this.repoLockRegistry,
    required this.jjCliRunner,
    required this.clock,
  });

  final JjRepositoryLockRegistry repoLockRegistry;
  final JjCliRunner jjCliRunner;
  final DateTime Function() clock;

  final Set<String> _recoveredHomes = <String>{};

  Future<List<BackgroundJobRecord>> recoverJobsForAgentHome(
    String agentHomeDir, {
    bool force = false,
    required void Function(BackgroundJobRecord record) dispatchJob,
  }) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final key = WorkspaceScopedRegistry.normalizePathKey(
      normalizedHome,
      resolveJjCanonicalStore: true,
    );
    if (!force && !_recoveredHomes.add(key)) {
      return const <BackgroundJobRecord>[];
    }
    if (force) {
      _recoveredHomes.add(key);
    }

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final allJobs = await store.listAll();
    final recovered = <BackgroundJobRecord>[];

    for (final job in allJobs) {
      if (job.status == BackgroundJobStatus.running) {
        final alreadyIntegratedChangeId = await _findIntegratedChangeId(
          agentHomeDir: normalizedHome,
          job: job,
        );
        if (alreadyIntegratedChangeId != null) {
          // Crash occurred right after integration -> clean leftover ws-retro without abandoning change.
          await _cleanupStaleRetroWorkspace(
            agentHomeDir: normalizedHome,
            jobId: job.jobId,
            abandonUnintegratedChange: false,
          );
          final finalized = job.copyWith(
            status: BackgroundJobStatus.completed,
            updatedAtUtc: clock().toUtc().toIso8601String(),
            result: BackgroundJobResult(
              action: job.result.action,
              mutatedSkills: job.result.mutatedSkills,
              journalAppended: job.result.journalAppended,
              integratedChangeId: alreadyIntegratedChangeId,
            ),
          );
          await store.save(finalized);
          recovered.add(finalized);
        } else {
          // Unintegrated crash -> clean stale ws-retro + abandon temp change, then retry if < 2 attempts.
          await _cleanupStaleRetroWorkspace(
            agentHomeDir: normalizedHome,
            jobId: job.jobId,
            abandonUnintegratedChange: true,
          );
          if (job.recoveryAttempts < 2) {
            final retried = job.copyWith(
              status: BackgroundJobStatus.pending,
              recoveryAttempts: job.recoveryAttempts + 1,
              updatedAtUtc: clock().toUtc().toIso8601String(),
            );
            await store.save(retried);
            dispatchJob(retried);
            recovered.add(retried);
          } else {
            final failed = job.copyWith(
              status: BackgroundJobStatus.failed,
              updatedAtUtc: clock().toUtc().toIso8601String(),
              result: BackgroundJobResult(
                errorMessage:
                    'Exceeded maximum recovery attempts (${job.recoveryAttempts}).',
              ),
            );
            await store.save(failed);
            recovered.add(failed);
          }
        }
      } else if (job.status == BackgroundJobStatus.pending) {
        dispatchJob(job);
        recovered.add(job);
      }
      // conflict_pending / completed / noop / failed / cancelled are preserved without re-running.
    }

    return recovered;
  }

  Future<String?> _findIntegratedChangeId({
    required String agentHomeDir,
    required BackgroundJobRecord job,
  }) async {
    if (job.result.integratedChangeId != null &&
        job.result.integratedChangeId!.trim().isNotEmpty) {
      return job.result.integratedChangeId!.trim();
    }
    if (!Directory(p.join(agentHomeDir, '.jj')).existsSync()) {
      return null;
    }
    final repoMutex = repoLockRegistry.mutexForWorkspace(agentHomeDir);
    return repoMutex.synchronized(() async {
      final res = await jjCliRunner.logLines(
        revset: 'description(substring:"job: ${job.jobId}")',
        template: r'change_id.short(12) ++ "\n"',
        ignoreWorkingCopy: true,
        workingDirectory: agentHomeDir,
      );
      if (!res.ok || res.value == null || res.value!.isEmpty) {
        return null;
      }
      return res.value!.first;
    });
  }

  Future<void> _cleanupStaleRetroWorkspace({
    required String agentHomeDir,
    required String jobId,
    required bool abandonUnintegratedChange,
  }) async {
    final wsName = JjWorkspaceOps.retroWorkspaceName(jobId);
    final wsRoot = JjWorkspaceOps.retroWorkspaceRoot(agentHomeDir, jobId);

    if (Directory(p.join(agentHomeDir, '.jj')).existsSync()) {
      final repoMutex = repoLockRegistry.mutexForWorkspace(agentHomeDir);
      await repoMutex.synchronized(() async {
        String? changeIdToAbandon;
        if (abandonUnintegratedChange &&
            Directory(p.join(wsRoot, '.jj')).existsSync()) {
          changeIdToAbandon = await jjCliRunner.readShortChangeId(
            rev: '@',
            ignoreWorkingCopy: true,
            workingDirectory: wsRoot,
          );
        }

        await jjCliRunner.workspaceForget(
          wsName,
          workingDirectory: agentHomeDir,
        );

        if (changeIdToAbandon != null) {
          await jjCliRunner.abandon(
            <String>[changeIdToAbandon],
            workingDirectory: agentHomeDir,
          );
        }
      });
    }

    final dir = Directory(wsRoot);
    if (dir.existsSync()) {
      for (var i = 0; i < 5; i++) {
        try {
          await dir.delete(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(Duration(milliseconds: 40 * (i + 1)));
        }
      }
    }
  }
}
