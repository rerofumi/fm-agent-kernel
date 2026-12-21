import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;

import '../growth_job_models.dart';
import '../retro_workspace_naming.dart';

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

  /// Evaluates a single unfinished (`running` / `pending`) growth job record
  /// for [BackgroundJobEngine] startup recovery ([D-2502], [D-2509]).
  Future<BackgroundJobRecoveryDecision> recoverRecord(
    BackgroundJobRecord job,
  ) async {
    if (job.serviceId != GrowthJobTypes.serviceId) {
      return const BackgroundJobRecoveryDecision.keepAsIs();
    }
    if (job.status == BackgroundJobStatus.pending) {
      return BackgroundJobRecoveryDecision.requeue(job);
    }
    if (job.status != BackgroundJobStatus.running) {
      return const BackgroundJobRecoveryDecision.keepAsIs();
    }

    final normalizedHome = p.normalize(p.absolute(job.agentHomeDir));
    final alreadyIntegratedChangeId = await _findIntegratedChangeId(
      agentHomeDir: normalizedHome,
      job: job,
    );
    final prevResult = GrowthJobRecordCodec.resultOf(job);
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
        result: GrowthJobResult(
          action: prevResult.action,
          mutatedSkills: prevResult.mutatedSkills,
          journalAppended: prevResult.journalAppended,
          integratedChangeId: alreadyIntegratedChangeId,
        ).toJson(),
      );
      return BackgroundJobRecoveryDecision.finalize(finalized);
    }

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
      return BackgroundJobRecoveryDecision.requeue(retried);
    }
    final failed = job.copyWith(
      status: BackgroundJobStatus.failed,
      updatedAtUtc: clock().toUtc().toIso8601String(),
      result: GrowthJobResult(
        errorMessage:
            'Exceeded maximum recovery attempts (${job.recoveryAttempts}).',
      ).toJson(),
    );
    return BackgroundJobRecoveryDecision.finalize(failed);
  }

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
    final allJobs = await store.listAll(serviceId: GrowthJobTypes.serviceId);
    final recovered = <BackgroundJobRecord>[];

    for (final job in allJobs) {
      if (job.status != BackgroundJobStatus.running &&
          job.status != BackgroundJobStatus.pending) {
        continue;
      }
      final decision = await recoverRecord(job);
      switch (decision.action) {
        case BackgroundJobRecoveryAction.requeue:
          final target = decision.updatedRecord ?? job;
          if (!identical(target, job)) {
            await store.save(target);
          }
          dispatchJob(target);
          recovered.add(target);
        case BackgroundJobRecoveryAction.finalize:
          final target = decision.updatedRecord ?? job;
          await store.save(target);
          recovered.add(target);
        case BackgroundJobRecoveryAction.keepAsIs:
          break;
      }
    }

    return recovered;
  }

  Future<String?> _findIntegratedChangeId({
    required String agentHomeDir,
    required BackgroundJobRecord job,
  }) async {
    final integrated =
        GrowthJobRecordCodec.resultOf(job).integratedChangeId?.trim();
    if (integrated != null && integrated.isNotEmpty) {
      return integrated;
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
    final wsName = RetroWorkspaceNaming.retroWorkspaceName(jobId);
    final wsRoot = RetroWorkspaceNaming.retroWorkspaceRoot(agentHomeDir, jobId);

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
