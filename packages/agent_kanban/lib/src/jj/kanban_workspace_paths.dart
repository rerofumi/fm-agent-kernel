import 'package:path/path.dart' as p;

import '../core_deps.dart';

/// Immutable result of inspecting or cascading `workspace update-stale` and conflict
/// detection on a stacked task node ([D-311], [D-1323]).
///
/// Transplanted verbatim from `StackedCascadeTaskResult` in
/// `agent_drivers` `jj_workspace_ops.dart`, the return element type of the
/// former `JjDriver.syncTaskWorkspaceAndCascade`
/// (`SyscallResult<({StackedCascadeTaskResult task, List<StackedCascadeTaskResult> cascaded, String opId})>`).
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

/// Kanban card/task workspace naming helpers ([D-2012] §1.3).
///
/// Extracted from `JjWorkspaceOps` in `agent_drivers` `jj_workspace_ops.dart`;
/// physical paths and logical names are preserved 100% for persistent
/// workspace compatibility. [JjWorkspaceOps.sanitizeIdToken] is reached via
/// `core_deps.dart`.
final class KanbanWorkspacePaths {
  const KanbanWorkspacePaths._();

  /// Card workspace name: `'ws-card-<sanitizedCardId>'`.
  static String cardWorkspaceName(String cardId) =>
      'ws-card-${JjWorkspaceOps.sanitizeIdToken(cardId)}';

  /// Card workspace host directory:
  /// `<repoRoot>/.agent_os/ws/card_<sanitizedCardId>`.
  static String cardWorkspaceRoot(String repoRoot, String cardId) => p.join(
        repoRoot,
        '.agent_os',
        'ws',
        'card_${JjWorkspaceOps.sanitizeIdToken(cardId)}',
      );

  /// Task workspace name: `'ws-task-$taskId'`.
  static String taskWorkspaceName(String taskId) => 'ws-task-$taskId';

  /// Task workspace host directory: `<repoRoot>/.agent_os/ws/task_$taskId`.
  static String taskWorkspaceRoot(String repoRoot, String taskId) => p.join(
        repoRoot,
        '.agent_os',
        'ws',
        'task_$taskId',
      );

  /// Returns `true` when [workspacePath] matches a managed isolated card/task
  /// workspace directory (`<repoRoot>/.agent_os/ws/card_*` or `task_*`).
  static bool isManagedWorkspacePath(String workspacePath) {
    final normalized = p.normalize(workspacePath.trim());
    if (normalized.isEmpty) {
      return false;
    }
    final segments = p.split(normalized);
    if (segments.length < 3) {
      return false;
    }
    final leaf = segments[segments.length - 1].toLowerCase();
    final parent = segments[segments.length - 2].toLowerCase();
    final grandParent = segments[segments.length - 3].toLowerCase();
    return grandParent == '.agent_os' &&
        parent == 'ws' &&
        (leaf.startsWith('card_') || leaf.startsWith('task_'));
  }
}
