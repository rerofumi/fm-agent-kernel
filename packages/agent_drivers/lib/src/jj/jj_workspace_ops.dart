import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
// ignore: depend_on_referenced_packages
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../audit/file_audit_log_sink.dart' as audit_sink;
import '../exec/win32_job_exec_driver.dart';

/// Metadata for an isolated Jujutsu workspace allocated for a Ring 3 child process ([D-307]).
class AllocatedWorkspace {
  const AllocatedWorkspace({
    required this.workspaceName,
    required this.workspaceRoot,
    required this.baseChangeId,
    required this.workingChangeId,
    required this.commitId,
    required this.currentOpId,
  });

  final String workspaceName;
  final String workspaceRoot;
  final String baseChangeId;
  final String workingChangeId;
  final String commitId;
  final String currentOpId;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'workspaceName': workspaceName,
        'workspaceRoot': workspaceRoot,
        'baseChangeId': baseChangeId,
        'workingChangeId': workingChangeId,
        'commitId': commitId,
        'currentOpId': currentOpId,
      };
}

/// Result of cleaning up an isolated Jujutsu workspace after child exit ([D-307]).
class WorkspaceCleanupResult {
  const WorkspaceCleanupResult({
    this.finalChangeId,
    this.finalCommitId,
    required this.cleanedUp,
  });

  final String? finalChangeId;
  final String? finalCommitId;
  final bool cleanedUp;
}

/// Immutable result of inspecting or cascading `workspace update-stale` and conflict
/// detection on a stacked task node ([D-311], [D-1323]).
class StackedCascadeTaskResult {
  StackedCascadeTaskResult({
    required this.taskId,
    required this.workingChangeId,
    required this.commitId,
    required this.hasConflicts,
    List<String> conflictedFiles = const <String>[],
    required this.state,
  }) : conflictedFiles = List<String>.unmodifiable(conflictedFiles);

  final String taskId;
  final String workingChangeId;
  final String commitId;
  final bool hasConflicts;
  final List<String> conflictedFiles;
  final String state;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'taskId': taskId,
        'workingChangeId': workingChangeId,
        'commitId': commitId,
        'hasConflicts': hasConflicts,
        'conflictedFiles': List<String>.from(conflictedFiles),
        'state': state,
      };
}

/// Pure VCS descriptor of a tracked named workspace and its working revision ([D-2005]).
@immutable
final class JjWorkspaceTarget {
  const JjWorkspaceTarget({
    required this.id,
    required this.workspaceRoot,
    required this.workingChangeId,
    required this.commitId,
  });

  /// Opaque caller correlation ID (never interpreted by `JjDriver`).
  final String id;
  final String workspaceRoot;
  final String workingChangeId;
  final String commitId;
}

/// Pure VCS revision metadata & conflict snapshot after inspection or `update-stale` ([D-2005]).
@immutable
final class JjWorkspaceRevisionStatus {
  JjWorkspaceRevisionStatus({
    required this.id,
    required this.workingChangeId,
    required this.commitId,
    required this.hasConflicts,
    List<String> conflictedFiles = const <String>[],
  }) : conflictedFiles = List<String>.unmodifiable(conflictedFiles);

  final String id;
  final String workingChangeId;
  final String commitId;
  final bool hasConflicts;
  final List<String> conflictedFiles;
}

/// Mode for resolving the base change when `baseChangeId` is omitted in
/// `JjDriver.allocateNamedWorkspace` ([D-2004]).
enum JjDefaultBaseStrategy {
  /// Non-destructively resolves the latest committed mainline base without advancing `@`
  /// (`resolveLatestCommittedMainlineBaseLocked(ignoreWorkingCopy: false)`).
  latestCommittedMainline,

  /// Ensures an active CoW transaction on `txContext` and branches from `txContext.workingChangeId`
  /// (`ensureActiveTransactionLocked`).
  activeTransactionWorkingChange,
}

/// Pure helpers for building and parsing `jj workspace` CLI operations ([D-307], [D-308]).
final class JjWorkspaceOps {
  const JjWorkspaceOps._();

  /// Safe named Jujutsu workspace identifier pattern (`[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}`) ([D-2004]).
  static final RegExp validWorkspaceNamePattern =
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,79}$');

  /// JSON Lines template for `jj workspace list` ([D-307]).
  static const String workspaceListJsonTemplate =
      r'"{\"name\":" ++ json(name) ++ '
      r'",\"change_id\":" ++ json(target.change_id().short(12)) ++ '
      r'",\"commit_id\":" ++ json(target.commit_id()) ++ '
      r'",\"parents\":" ++ json(target.parents().map(|c| c.change_id().short(12))) ++ '
      r'",\"empty\":" ++ json(target.empty()) ++ '
      r'"}\n"';

  /// Non-destructive JSON template for `sys_jj_conflicts` ([D-310]).
  static const String conflictsJsonTemplate =
      r'"{\"change_id\":" ++ json(change_id.short(12)) ++ '
      r'",\"commit_id\":" ++ json(commit_id) ++ '
      r'",\"conflict\":" ++ json(conflict) ++ '
      r'",\"files\":" ++ json(conflicted_files.map(|e| e.path())) ++ '
      r'"}\n"';

  /// Normalizes `conflicted_files` paths into POSIX `/workspace/<relPath>` form
  /// and filters out protected or out-of-scope paths when [namespace] is given ([D-310]).
  static List<String> normalizeConflictedVirtualPaths(
    Iterable<dynamic> rawFiles, {
    VfsNamespace? namespace,
  }) {
    final normalized = <String>[];
    final seen = <String>{};
    for (final item in rawFiles) {
      if (item is! String) {
        continue;
      }
      var rel = item.replaceAll('\\', '/').trim();
      while (rel.startsWith('/')) {
        rel = rel.substring(1);
      }
      if (rel.isEmpty) {
        continue;
      }
      final vPath = '/workspace/$rel';
      if (namespace != null) {
        final check = namespace.resolveVirtualPath(
          vPath,
          allowRoot: false,
          checkProtected: true,
          checkSymlinks: false,
        );
        if (!check.ok) {
          continue;
        }
      }
      if (seen.add(vPath)) {
        normalized.add(vPath);
      }
    }
    return normalized;
  }

  /// Sanitizes an arbitrary identifier token for safe use in `jj` workspace names and host paths ([D-813]).
  static String sanitizeIdToken(String raw) {
    final sanitized = raw
        .trim()
        .replaceAll(RegExp(r'[^a-zA-Z0-9_-]+'), '_')
        .replaceAll(RegExp(r'^_+|_+$'), '');
    if (sanitized.isEmpty) {
      return 'id';
    }
    return sanitized.length > 64 ? sanitized.substring(0, 64) : sanitized;
  }

  /// Derives a deterministic, filesystem- and jj-safe 8-char identifier (`[a-z0-9]{8}`) from [sessionId] ([D-813]).
  static String sessionShortId(String sessionId) {
    final alnum = sessionId.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    final digest = sha256.convert(utf8.encode(sessionId)).toString();
    final prefixLen = alnum.length >= 4 ? 4 : alnum.length;
    final prefix = alnum.substring(0, prefixLen);
    final suffix = digest.substring(0, 8 - prefixLen);
    return '$prefix$suffix';
  }

  /// Worker workspace name ([D-307], [D-813]):
  /// - When [sessionShortId] is provided: `'ws-$sessionShortId-p$pid'`.
  /// - When [sessionShortId] is omitted/empty: `'ws-$pid'` (legacy Stage 3 compatibility).
  static String workspaceNameForPid(
    Pid pid, {
    String? sessionShortId,
  }) =>
      (sessionShortId != null && sessionShortId.trim().isNotEmpty)
          ? 'ws-${sessionShortId.trim()}-p$pid'
          : 'ws-$pid';

  /// Worker workspace host directory ([D-307], [D-813]):
  /// - With [sessionShortId]: `<mainWorkspaceRoot>/.agent_os/ws/<sessionShortId>_p<pid>`.
  /// - Without [sessionShortId]: `<mainWorkspaceRoot>/.agent_os/ws/<pid>`.
  static String workspaceRootForPid(
    String mainWorkspaceRoot,
    Pid pid, {
    String? sessionShortId,
  }) {
    final leaf = (sessionShortId != null && sessionShortId.trim().isNotEmpty)
        ? '${sessionShortId.trim()}_p$pid'
        : '$pid';
    return p.normalize(
      p.absolute(p.join(mainWorkspaceRoot, '.agent_os', 'ws', leaf)),
    );
  }

  static String taskWorkspaceName(String taskId) => 'ws-task-$taskId';

  static String taskWorkspaceRoot(String mainWorkspaceRoot, String taskId) =>
      p.normalize(
        p.absolute(p.join(mainWorkspaceRoot, '.agent_os', 'ws', 'task_$taskId')),
      );

  /// Retrospective runner workspace name (`[D-811]`, `[D-813]`): `'ws-retro-<sanitizedJobId>'`.
  static String retroWorkspaceName(String jobId) =>
      'ws-retro-${sanitizeIdToken(jobId)}';

  /// Retrospective runner workspace host directory (`[D-811]`, `[D-813]`).
  static String retroWorkspaceRoot(String agentHomeDir, String jobId) =>
      p.normalize(
        p.absolute(
          p.join(
            agentHomeDir,
            '.agent_os',
            'ws',
            'retro_${sanitizeIdToken(jobId)}',
          ),
        ),
      );

  /// Phase 4 forward-compatible card workspace name (`[D-813]`): `'ws-card-<sanitizedCardId>'`.
  static String cardWorkspaceName(String cardId) =>
      'ws-card-${sanitizeIdToken(cardId)}';

  /// Phase 4 forward-compatible card workspace host directory (`[D-813]`).
  static String cardWorkspaceRoot(String mainWorkspaceRoot, String cardId) =>
      p.normalize(
        p.absolute(
          p.join(
            mainWorkspaceRoot,
            '.agent_os',
            'ws',
            'card_${sanitizeIdToken(cardId)}',
          ),
        ),
      );

  /// Ensures `<workspaceHostRoot>/.agent_os/.gitignore` (`*`) exists so internal
  /// agent files (Mode A Kanban JSONs, workspaces, logs) never pollute the target VCS ([D-903]).
  static void ensureAgentOsGitignoreSync(String workspaceHostRoot) {
    audit_sink.ensureAgentOsGitignoreSync(workspaceHostRoot);
  }

  /// Runs `dart pub get --offline` when `pubspec.yaml` exists in [workspaceRoot] ([D-905] §4.2).
  ///
  /// In SDK-excluded standalone AOT environments where `dart` is absent from `PATH`
  /// (`ProcessException`), logs a warning to `stderr` and returns `success(false)` so
  /// card workspace creation continues cleanly. Returns `failure(PUB_GET_OFFLINE_FAILED)`
  /// only when `dart` executes and exits non-zero (or throws an unexpected error).
  static Future<SyscallResult<bool>> runDartPubGetOfflineSafe({
    required String workspaceRoot,
    String dartExecutable = 'dart',
    Map<String, String>? environment,
    Duration timeout = const Duration(seconds: 60),
  }) async {
    final pubspecFile = File(p.join(workspaceRoot, 'pubspec.yaml'));
    if (!pubspecFile.existsSync()) {
      return const SyscallResult<bool>.success(false);
    }

    try {
      final pubRes = await Process.run(
        dartExecutable,
        const <String>['pub', 'get', '--offline'],
        workingDirectory: workspaceRoot,
        runInShell: false,
        environment:
            environment ?? Win32JobExecDriver.buildSanitizedEnvironment(),
      ).timeout(timeout);
      if (pubRes.exitCode != 0) {
        return SyscallResult<bool>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'PUB_GET_OFFLINE_FAILED',
            message:
                'dart pub get --offline failed in $workspaceRoot (exit=${pubRes.exitCode}): ${pubRes.stderr}',
            recoverable: true,
          ),
        );
      }
      return const SyscallResult<bool>.success(true);
    } on ProcessException {
      stderr.writeln(
        '[jj_workspace] Skipped dart pub get --offline (dart executable not in PATH).',
      );
      return const SyscallResult<bool>.success(false);
    } on Object catch (e) {
      return SyscallResult<bool>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'PUB_GET_OFFLINE_FAILED',
          message: 'dart pub get --offline threw error: $e',
          recoverable: true,
        ),
      );
    }
  }

  static List<String> buildWorkspaceAddArgs({
    required String workspaceRoot,
    required String workspaceName,
    required String baseChangeId,
    String? description,
  }) {
    final normalizedRoot = p.normalize(p.absolute(workspaceRoot));
    final desc = (description != null && description.trim().isNotEmpty)
        ? description.trim()
        : 'agent-os: $workspaceName';
    return <String>[
      'workspace',
      'add',
      '--no-colocate',
      normalizedRoot,
      '--name',
      workspaceName,
      '-r',
      baseChangeId,
      '-m',
      desc,
    ];
  }

  static List<String> buildWorkspaceForgetArgs(String workspaceName) =>
      <String>['workspace', 'forget', workspaceName];

  static List<String> buildWorkspaceUpdateStaleArgs() =>
      const <String>['workspace', 'update-stale'];

  static List<String> buildWorkspaceListArgs() => const <String>[
        'workspace',
        'list',
        '--ignore-working-copy',
        '-T',
        workspaceListJsonTemplate,
      ];

  static bool isStaleWorkingCopyError(String stderrText) =>
      stderrText.toLowerCase().contains('working copy is stale');

  static List<Map<String, dynamic>> parseWorkspaceListJsonLines(
    String stdoutText,
  ) {
    final results = <Map<String, dynamic>>[];
    for (final rawLine in LineSplitter.split(stdoutText)) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }
      final decoded = jsonDecode(line);
      if (decoded is Map<String, dynamic>) {
        results.add(decoded);
      }
    }
    return results;
  }
}
