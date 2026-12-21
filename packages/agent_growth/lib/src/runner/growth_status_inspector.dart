import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show WorkspaceScopedRegistry, listPersonaIdsInBotHome;
import 'package:path/path.dart' as p;

import '../growth_job_models.dart';
import '../retro_workspace_naming.dart';

/// Structured notification payload for `_fm_agent_os/growth_event` ([D-811] §4.4, [D-814], [D-914], [D-1919]).
class GrowthEvent {
  GrowthEvent({
    required this.agentHomeDir,
    required this.personaId,
    required this.jobId,
    required this.kind,
    List<String> skills = const <String>[],
    this.jjChangeId,
    List<String> conflictedFiles = const <String>[],
    String? contextId,
    this.runPhase = 'retrospective',
    this.triggerReason,
    this.noopReason,
    this.errorMessage,
  })  : skills = List<String>.unmodifiable(skills),
        conflictedFiles = List<String>.unmodifiable(conflictedFiles),
        contextId = (contextId != null && contextId.trim().isNotEmpty)
            ? contextId.trim()
            : 'retro:$jobId';

  final String agentHomeDir;
  final String personaId;
  final String jobId;

  /// One of `'job_started'`, `'skill_created'`, `'skill_patched'`,
  /// `'skill_consolidated'`, `'skill_promoted'`, `'skill_promoted_shared'`,
  /// `'growth_reverted'`, `'journal_appended'`, `'noop'`, `'conflict_pending'`,
  /// `'job_failed'`.
  final String kind;
  final List<String> skills;
  final String? jjChangeId;
  final List<String> conflictedFiles;

  /// Context identifier (`'retro:<jobId>'` for retrospective jobs, `'growth:governance'` for promotions/reverts; [D-914]).
  final String contextId;

  /// Execution phase identifier (defaults to `'retrospective'`; [D-914]).
  final String runPhase;

  /// Trigger reason for the job (e.g. `'idle_after_task'`, `'manual_reflect'`, `'card_done'`) ([D-1410]).
  final String? triggerReason;

  /// Diagnostic explanation when `kind == 'noop'` ([D-1410]).
  final String? noopReason;

  /// Failure explanation when `kind == 'job_failed'` ([D-1410]).
  final String? errorMessage;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'agentHomeDir': agentHomeDir,
        'personaId': personaId,
        'contextId': contextId,
        'runPhase': runPhase,
        'actor': <String, dynamic>{
          'personaId': personaId,
          'contextId': contextId,
          'runPhase': runPhase,
        },
        'jobId': jobId,
        'kind': kind,
        'skills': skills,
        'jjChangeId': jjChangeId,
        if (conflictedFiles.isNotEmpty) 'conflictedFiles': conflictedFiles,
        if (triggerReason != null) 'triggerReason': triggerReason,
        if (noopReason != null) 'noopReason': noopReason,
        if (errorMessage != null) 'errorMessage': errorMessage,
      };
}

/// Growth timeline entry parsed from Bot Home `jj` history ([D-811] §4.4, [D-913] §5.1).
class GrowthTimelineEntry {
  GrowthTimelineEntry({
    required this.changeId,
    required this.commitId,
    required this.description,
    String? personaId,
    this.timestamp = '',
    List<String> changedFiles = const <String>[],
    this.diffStat = '',
  })  : personaId = (personaId != null && personaId.trim().isNotEmpty)
            ? personaId.trim()
            : extractPersonaIdFromDescription(description),
        changedFiles = List<String>.unmodifiable(changedFiles);

  final String changeId;
  final String commitId;
  final String description;
  final String personaId;
  final String timestamp;
  final List<String> changedFiles;
  final String diffStat;

  /// Extracts `<personaId>` from `[growth:<personaId>]` or `[genesis:<personaId>]` commit descriptions.
  static String extractPersonaIdFromDescription(String description) {
    final match = RegExp(r'\[(?:growth|genesis):([a-zA-Z0-9_-]+)\]')
        .firstMatch(description);
    return match?.group(1) ?? 'default';
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'changeId': changeId,
        'commitId': commitId,
        'description': description,
        'personaId': personaId,
        'timestamp': timestamp,
        'changedFiles': changedFiles,
        'diffStat': diffStat,
      };
}

/// Combined growth timeline, pending conflict jobs, and shared skill promotion proposals
/// for `/growth` (`_fm_agent_os/growth_timeline`; [D-811] §4.4, [D-913] §5.1).
class GrowthTimelineSnapshot {
  GrowthTimelineSnapshot({
    List<GrowthTimelineEntry> commits = const <GrowthTimelineEntry>[],
    List<BackgroundJobRecord> conflictPendingJobs =
        const <BackgroundJobRecord>[],
    List<Map<String, dynamic>> sharedSkillProposals =
        const <Map<String, dynamic>>[],
  })  : commits = List<GrowthTimelineEntry>.unmodifiable(commits),
        conflictPendingJobs =
            List<BackgroundJobRecord>.unmodifiable(conflictPendingJobs),
        sharedSkillProposals = List<Map<String, dynamic>>.unmodifiable(
          sharedSkillProposals
              .map((m) => Map<String, dynamic>.unmodifiable(m)),
        );

  final List<GrowthTimelineEntry> commits;
  final List<BackgroundJobRecord> conflictPendingJobs;
  final List<Map<String, dynamic>> sharedSkillProposals;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'commits': commits.map((c) => c.toJson()).toList(growable: false),
        'conflictPendingJobs': conflictPendingJobs
            .map(GrowthJobRecordCodec.toWireCompatJson)
            .toList(growable: false),
        'sharedSkillProposals': sharedSkillProposals,
      };
}

/// Read-only view of a buffered session trajectory exposed to [GrowthStatusInspector].
class GrowthPendingBufferSnapshot {
  const GrowthPendingBufferSnapshot({
    required this.agentHomeDir,
    required this.personaId,
    required this.originSessionId,
    required this.bufferedTurnCount,
    required this.bufferedFrictionCount,
    required this.activatedSkillNames,
    required this.editedFileCount,
  });

  final String agentHomeDir;
  final String personaId;
  final String originSessionId;
  final int bufferedTurnCount;
  final int bufferedFrictionCount;
  final List<String> activatedSkillNames;
  final int editedFileCount;
}

/// Read-only view of an active idle timer exposed to [GrowthStatusInspector].
class GrowthIdleTimerSnapshot {
  const GrowthIdleTimerSnapshot({
    required this.sessionId,
    required this.agentHomeDir,
    required this.personaId,
    required this.dueAtUtc,
  });

  final String sessionId;
  final String agentHomeDir;
  final String personaId;
  final DateTime dueAtUtc;
}

/// Read-only inspector for Bot Home growth timelines, shared skill proposals,
/// job status counts, and real-time growth status snapshots ([D-811], [D-1410], [D-1919]).
class GrowthStatusInspector {
  const GrowthStatusInspector({
    required this.repoLockRegistry,
    required this.jjCliRunner,
    required this.clock,
  });

  final JjRepositoryLockRegistry repoLockRegistry;
  final JjCliRunner jjCliRunner;
  final DateTime Function() clock;

  /// Queries Bot Home `[growth:*]` / `[genesis:*]` commit history, changed files/diff stats,
  /// `conflict_pending` jobs, and shared skill promotion proposals ([D-811] §4.4, [D-913] §5.1, `TA-P4-03`).
  Future<GrowthTimelineSnapshot> growthTimeline(String agentHomeDir) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final commits = <GrowthTimelineEntry>[];

    if (Directory(p.join(normalizedHome, '.jj')).existsSync()) {
      final repoMutex = repoLockRegistry.mutexForWorkspace(normalizedHome);
      await repoMutex.synchronized(() async {
        const timelineTemplate =
            r'"{\"change_id\":" ++ json(change_id.short(12)) ++ '
            r'",\"commit_id\":" ++ json(commit_id) ++ '
            r'",\"description\":" ++ json(description) ++ '
            r'",\"timestamp\":" ++ json(committer.timestamp()) ++ '
            r'"}\n"';
        final logRes = await jjCliRunner.logJson(
          revset:
              'description(substring:"[growth:") | description(substring:"[genesis:")',
          template: timelineTemplate,
          ignoreWorkingCopy: true,
          workingDirectory: normalizedHome,
        );
        if (logRes.ok && logRes.value != null) {
          for (final decoded in logRes.value!) {
            final changeId = (decoded['change_id'] as String?) ?? '';
            final commitId = (decoded['commit_id'] as String?) ?? '';
            final description =
                ((decoded['description'] as String?) ?? '').trim();
            final timestamp = ((decoded['timestamp'] as String?) ?? '').trim();
            final changedFiles = changeId.isEmpty
                ? const <String>[]
                : await _readChangedFilesLocked(normalizedHome, changeId);
            final diffStat = changeId.isEmpty
                ? ''
                : await _readDiffStatLocked(normalizedHome, changeId);
            commits.add(
              GrowthTimelineEntry(
                changeId: changeId,
                commitId: commitId,
                description: description,
                timestamp: timestamp,
                changedFiles: changedFiles,
                diffStat: diffStat,
              ),
            );
          }
        }
      });
    }

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final conflictPending = await store.listAll(
      serviceId: GrowthJobTypes.serviceId,
      status: BackgroundJobStatus.conflictPending,
    );
    final proposals = await _loadSharedSkillProposals(normalizedHome);

    return GrowthTimelineSnapshot(
      commits: commits,
      conflictPendingJobs: conflictPending,
      sharedSkillProposals: proposals,
    );
  }

  /// Returns counts of `pending`, `running`, and `conflictPending` jobs for `_fm_agent_os/status`.
  Future<Map<String, int>> statusCountsForAgentHome(String agentHomeDir) async {
    final store = BackgroundJobStore(
      agentHomeDir: p.normalize(p.absolute(agentHomeDir)),
    );
    final all = await store.listAll(serviceId: GrowthJobTypes.serviceId);
    var pending = 0;
    var running = 0;
    var conflictPending = 0;
    for (final j in all) {
      switch (j.status) {
        case BackgroundJobStatus.pending:
          pending += 1;
        case BackgroundJobStatus.running:
          running += 1;
        case BackgroundJobStatus.conflictPending:
          conflictPending += 1;
        case BackgroundJobStatus.completed:
        case BackgroundJobStatus.noop:
        case BackgroundJobStatus.failed:
        case BackgroundJobStatus.cancelled:
          break;
      }
    }
    return <String, int>{
      'pending': pending,
      'running': running,
      'conflictPending': conflictPending,
    };
  }

  /// Non-destructive, lock-free real-time snapshot of retrospective buffers, idle timers,
  /// active reflecting jobs, and recent job history for [agentHomeDir] ([D-1410]).
  Future<Map<String, dynamic>> inspectGrowthStatus(
    String agentHomeDir, {
    int recentJobLimit = 30,
    required int inFlightJobCount,
    required Duration retrospectiveIdleDelay,
    required Iterable<GrowthPendingBufferSnapshot> pendingBuffers,
    required Iterable<GrowthIdleTimerSnapshot> idleTimers,
    required Map<String, String> runningJobIdsByHomePersona,
  }) async {
    final normalizedHome = p.normalize(p.absolute(agentHomeDir));
    final normHomeKey = WorkspaceScopedRegistry.normalizePathKey(
      normalizedHome,
      resolveJjCanonicalStore: true,
    );
    final nowUtc = clock().toUtc();

    final store = BackgroundJobStore(agentHomeDir: normalizedHome);
    final allJobs = List<BackgroundJobRecord>.from(
      await store.listAll(serviceId: GrowthJobTypes.serviceId),
    )
      ..sort((a, b) {
        final updatedCmp = b.updatedAtUtc.compareTo(a.updatedAtUtc);
        if (updatedCmp != 0) {
          return updatedCmp;
        }
        final createdCmp = b.createdAtUtc.compareTo(a.createdAtUtc);
        if (createdCmp != 0) {
          return createdCmp;
        }
        return b.jobId.compareTo(a.jobId);
      });

    final personaOrder = <String>[];
    final seenPersonas = <String>{};
    void addPersona(String id) {
      final trimmed = id.trim();
      if (trimmed.isNotEmpty && seenPersonas.add(trimmed.toLowerCase())) {
        personaOrder.add(trimmed);
      }
    }

    for (final id in listPersonaIdsInBotHome(normalizedHome)) {
      addPersona(id);
    }
    for (final buf in pendingBuffers) {
      if (WorkspaceScopedRegistry.normalizePathKey(
            buf.agentHomeDir,
            resolveJjCanonicalStore: true,
          ) ==
          normHomeKey) {
        addPersona(buf.personaId);
      }
    }
    for (final meta in idleTimers) {
      if (WorkspaceScopedRegistry.normalizePathKey(
            meta.agentHomeDir,
            resolveJjCanonicalStore: true,
          ) ==
          normHomeKey) {
        addPersona(meta.personaId);
      }
    }
    for (final job in allJobs) {
      addPersona(GrowthJobRecordCodec.personaIdOf(job));
    }

    final personaSnapshots = <Map<String, dynamic>>[];
    for (final personaId in personaOrder) {
      final personaLower = personaId.toLowerCase();
      final lockKey =
          '$normHomeKey::${GrowthJobRecordCodec.scopeKeyForPersona(personaId)}';
      String? activeRunningJobId = runningJobIdsByHomePersona[lockKey];
      if (activeRunningJobId == null) {
        for (final entry in runningJobIdsByHomePersona.entries) {
          if (entry.key.toLowerCase() == lockKey.toLowerCase()) {
            activeRunningJobId = entry.value;
            break;
          }
        }
      }

      var pendingCount = 0;
      var conflictCount = 0;
      BackgroundJobRecord? lastTerminal;
      for (final job in allJobs) {
        if (GrowthJobRecordCodec.personaIdOf(job).trim().toLowerCase() !=
            personaLower) {
          continue;
        }
        if (job.status == BackgroundJobStatus.pending) {
          pendingCount += 1;
        } else if (job.status == BackgroundJobStatus.conflictPending) {
          conflictCount += 1;
        }
        if (lastTerminal == null &&
            (job.status == BackgroundJobStatus.completed ||
                job.status == BackgroundJobStatus.noop ||
                job.status == BackgroundJobStatus.failed ||
                job.status == BackgroundJobStatus.conflictPending ||
                job.status == BackgroundJobStatus.cancelled)) {
          lastTerminal = job;
        }
      }

      GrowthPendingBufferSnapshot? matchingBuffer;
      for (final buf in pendingBuffers) {
        if (WorkspaceScopedRegistry.normalizePathKey(
                  buf.agentHomeDir,
                  resolveJjCanonicalStore: true,
                ) ==
                normHomeKey &&
            buf.personaId.trim().toLowerCase() == personaLower) {
          matchingBuffer = buf;
          break;
        }
      }

      GrowthIdleTimerSnapshot? matchingTimer;
      for (final meta in idleTimers) {
        if (WorkspaceScopedRegistry.normalizePathKey(
                  meta.agentHomeDir,
                  resolveJjCanonicalStore: true,
                ) ==
                normHomeKey &&
            meta.personaId.trim().toLowerCase() == personaLower) {
          matchingTimer = meta;
          break;
        }
      }

      final remainingMs = matchingTimer == null
          ? 0
          : max(0, matchingTimer.dueAtUtc.difference(nowUtc).inMilliseconds);

      personaSnapshots.add(<String, dynamic>{
        'personaId': personaId,
        'isReflecting': activeRunningJobId != null,
        'activeRunningJobId': activeRunningJobId,
        'pendingJobCount': pendingCount,
        'conflictPendingCount': conflictCount,
        'pendingBuffer': matchingBuffer == null
            ? <String, dynamic>{
                'hasBuffer': false,
                'sessionId': null,
                'bufferedTurnCount': 0,
                'bufferedFrictionCount': 0,
                'activatedSkills': const <String>[],
                'editedFileCount': 0,
              }
            : <String, dynamic>{
                'hasBuffer': true,
                'sessionId': matchingBuffer.originSessionId,
                'bufferedTurnCount': matchingBuffer.bufferedTurnCount,
                'bufferedFrictionCount': matchingBuffer.bufferedFrictionCount,
                'activatedSkills': matchingBuffer.activatedSkillNames,
                'editedFileCount': matchingBuffer.editedFileCount,
              },
        'idleTimer': matchingTimer == null
            ? <String, dynamic>{
                'active': false,
                'sessionId': null,
                'dueAtUtc': null,
                'remainingMs': 0,
              }
            : <String, dynamic>{
                'active': true,
                'sessionId': matchingTimer.sessionId,
                'dueAtUtc': matchingTimer.dueAtUtc.toIso8601String(),
                'remainingMs': remainingMs,
              },
        'lastCompletedOrTerminalJob': () {
          final terminal = lastTerminal;
          if (terminal == null) {
            return null;
          }
          final lastResult = GrowthJobRecordCodec.resultOf(terminal);
          return <String, dynamic>{
            'jobId': terminal.jobId,
            'status': terminal.status.wireValue,
            'triggerReason': GrowthJobRecordCodec.triggerReasonOf(terminal),
            'updatedAtUtc': terminal.updatedAtUtc,
            'action': lastResult.action,
            'mutatedSkills': List<String>.from(lastResult.mutatedSkills),
            'noopReason': lastResult.noopReason,
            'errorMessage': lastResult.errorMessage,
            'conflictedFiles': List<String>.from(lastResult.conflictedFiles),
          };
        }(),
      });
    }

    final limitedJobs = recentJobLimit <= 0
        ? const <BackgroundJobRecord>[]
        : (allJobs.length <= recentJobLimit
            ? allJobs
            : allJobs.sublist(0, recentJobLimit));
    final recentJobMaps = limitedJobs.map((job) {
      final wsName = RetroWorkspaceNaming.retroWorkspaceName(job.jobId);
      final wsRoot = RetroWorkspaceNaming.retroWorkspaceRoot(
        normalizedHome,
        job.jobId,
      );
      final jobResult = GrowthJobRecordCodec.resultOf(job);
      return <String, dynamic>{
        'jobId': job.jobId,
        'personaId': GrowthJobRecordCodec.personaIdOf(job),
        'kind': job.jobType,
        'status': job.status.wireValue,
        'triggerReason': GrowthJobRecordCodec.triggerReasonOf(job),
        'originSessionId': GrowthJobRecordCodec.originSessionIdOf(job),
        'createdAtUtc': job.createdAtUtc,
        'updatedAtUtc': job.updatedAtUtc,
        'retroWorkspaceName': wsName,
        'retroWorkspaceExists': Directory(wsRoot).existsSync(),
        'result': jobResult.toJson(),
      };
    }).toList(growable: false);

    return <String, dynamic>{
      'agentHomeDir': normalizedHome,
      'timestampUtc': nowUtc.toIso8601String(),
      'inFlightJobCount': inFlightJobCount,
      'retrospectiveIdleDelaySeconds': retrospectiveIdleDelay.inSeconds,
      'personas': personaSnapshots,
      'recentJobs': recentJobMaps,
    };
  }

  Future<List<String>> _readChangedFilesLocked(
    String normalizedHome,
    String rev,
  ) async {
    final res = await jjCliRunner.diffSummary(
      rev: rev,
      ignoreWorkingCopy: true,
      workingDirectory: normalizedHome,
    );
    if (!res.ok) {
      return const <String>[];
    }
    final files = <String>[];
    for (final line in const LineSplitter().convert(res.value!)) {
      final trimmed = line.trim();
      if (trimmed.isEmpty) {
        continue;
      }
      final spaceIdx = trimmed.indexOf(' ');
      final relPath = (spaceIdx >= 0 ? trimmed.substring(spaceIdx + 1) : trimmed)
          .trim()
          .replaceAll(r'\', '/');
      if (relPath.isNotEmpty) {
        files.add(relPath);
      }
    }
    return files;
  }

  Future<String> _readDiffStatLocked(
    String normalizedHome,
    String rev,
  ) async {
    final res = await jjCliRunner.diffStat(
      rev: rev,
      ignoreWorkingCopy: true,
      workingDirectory: normalizedHome,
    );
    return res.ok ? res.value! : '';
  }

  Future<List<Map<String, dynamic>>> _loadSharedSkillProposals(
    String normalizedHome,
  ) async {
    final proposalsDir =
        Directory(p.join(normalizedHome, 'board', 'proposals'));
    if (!proposalsDir.existsSync()) {
      return const <Map<String, dynamic>>[];
    }
    final proposals = <Map<String, dynamic>>[];
    try {
      final entities = proposalsDir.listSync(followLinks: false);
      for (final entity in entities) {
        if (entity is! File) {
          continue;
        }
        final base = p.basename(entity.path);
        if (!base.startsWith('shared_skill_') || !base.endsWith('.json')) {
          continue;
        }
        try {
          final decoded = jsonDecode(await entity.readAsString());
          if (decoded is Map<String, dynamic>) {
            proposals.add(<String, dynamic>{
              ...decoded,
              'fileName': base,
            });
          }
        } on Object {
          // Skip unreadable/corrupted proposal files non-fatally.
        }
      }
    } on FileSystemException {
      return const <Map<String, dynamic>>[];
    }

    proposals.sort((a, b) {
      final aProposed = (a['status'] as String?) == 'proposed' ? 0 : 1;
      final bProposed = (b['status'] as String?) == 'proposed' ? 0 : 1;
      if (aProposed != bProposed) {
        return aProposed.compareTo(bProposed);
      }
      final aName = (a['fileName'] as String?) ?? '';
      final bName = (b['fileName'] as String?) ?? '';
      return aName.compareTo(bName);
    });
    return proposals;
  }
}
