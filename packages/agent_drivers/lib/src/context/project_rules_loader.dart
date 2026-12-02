import 'dart:io';

import 'package:agent_domain/agent_domain.dart';
import 'package:path/path.dart' as p;

/// Loads `<targetWorkspaceDir>/AGENTS.md` for Slot 4 (`project_rules`) while preventing Bot Home misreads ([D-802], [D-805]).
class ProjectRulesLoader {
  const ProjectRulesLoader();

  /// Loads project rules for [roots].
  ///
  /// When [ExecutionRoots.isTargetDerivedFromAgentHome] is `true`, strictly skips
  /// `<targetWorkspaceDir>/AGENTS.md` so the default Bot's role file is never
  /// misclassified as external project rules (`REQ-01.3`).
  ContextSlotInput load(ExecutionRoots roots) {
    if (roots.isTargetDerivedFromAgentHome) {
      return const ContextSlotInput();
    }

    final agentsPath = p.normalize(
      p.join(roots.targetWorkspaceDir, 'AGENTS.md'),
    );
    final file = File(agentsPath);
    if (!file.existsSync()) {
      return const ContextSlotInput();
    }
    try {
      final content = file.readAsStringSync();
      return ContextSlotInput(
        content: content,
        sourcePath: agentsPath,
      );
    } on FileSystemException {
      return const ContextSlotInput();
    }
  }
}
