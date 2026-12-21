import 'package:agent_drivers/agent_drivers.dart';
import 'package:path/path.dart' as p;

/// Retrospective isolated workspace naming helpers moved out of `JjWorkspaceOps` ([D-811], [D-813], [D-2507]).
abstract final class RetroWorkspaceNaming {
  /// Retrospective runner workspace name (`[D-811]`, `[D-813]`): `'ws-retro-<sanitizedJobId>'`.
  static String retroWorkspaceName(String jobId) =>
      'ws-retro-${JjWorkspaceOps.sanitizeIdToken(jobId)}';

  /// Retrospective runner workspace host directory (`[D-811]`, `[D-813]`).
  static String retroWorkspaceRoot(String agentHomeDir, String jobId) =>
      p.normalize(
        p.absolute(
          p.join(
            agentHomeDir,
            '.agent_os',
            'ws',
            'retro_${JjWorkspaceOps.sanitizeIdToken(jobId)}',
          ),
        ),
      );
}
