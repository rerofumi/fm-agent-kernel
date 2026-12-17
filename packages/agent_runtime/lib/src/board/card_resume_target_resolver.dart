import 'package:agent_domain/agent_domain.dart';
import 'package:path/path.dart' as p;

/// Resolved resume coordinates for `board_answer_input` across both Mode B/C and Mode A ([D-912], `RV-005`).
class CardResumeTarget {
  const CardResumeTarget({
    required this.personaId,
    required this.contextId,
    required this.cwd,
    required this.agentHomeDir,
    required this.stateRootDir,
  });

  final String personaId;
  final String contextId;
  final String cwd;
  final String? agentHomeDir;
  final String stateRootDir;
}

/// Resolves the cross-restart resume target (`personaId`, `contextId`, `cwd`, `agentHomeDir`, `stateRootDir`)
/// for a `needs_input` [BoardCard] in both Mode B/C and Mode A ([D-912] §4.2(4), `RV-005`).
CardResumeTarget resolveCardResumeTarget({
  required BoardCard card,
  String? agentHomeDir,
}) {
  final hasBotHome = agentHomeDir != null && agentHomeDir.trim().isNotEmpty;
  final normalizedHome =
      hasBotHome ? p.normalize(p.absolute(agentHomeDir.trim())) : null;
  final normalizedCwd = p.normalize(
    p.absolute(
      card.workspaceRoot.trim().isNotEmpty
          ? card.workspaceRoot.trim()
          : card.targetWorkspaceDir,
    ),
  );

  var contextId = 'card:${card.cardId}';
  String? pendingPersona;
  final rawKey = card.pendingInput?.sessionKey?.trim();
  if (rawKey != null && rawKey.isNotEmpty) {
    final sepIdx = rawKey.indexOf('::');
    if (sepIdx > 0 && sepIdx + 2 < rawKey.length) {
      pendingPersona = rawKey.substring(0, sepIdx).trim();
      final parsedCtx = rawKey.substring(sepIdx + 2).trim();
      if (parsedCtx.isNotEmpty) {
        contextId = parsedCtx;
      }
    } else if (rawKey.startsWith('card:')) {
      contextId = rawKey;
    }
  }

  if (normalizedHome != null) {
    final String personaId;
    if (pendingPersona != null && pendingPersona.isNotEmpty) {
      // Pending input sessionKey owner takes highest priority so paused `:review`
      // sessions resume under their reviewer persona rather than assignee ([D-1508]).
      personaId = pendingPersona;
    } else if (contextId.endsWith(':review')) {
      personaId = (card.reviewerPersonaId != null &&
              card.reviewerPersonaId!.trim().isNotEmpty)
          ? card.reviewerPersonaId!.trim()
          : ((card.assigneePersonaId != null &&
                  card.assigneePersonaId!.trim().isNotEmpty)
              ? card.assigneePersonaId!.trim()
              : 'default');
    } else {
      personaId = (card.assigneePersonaId != null &&
              card.assigneePersonaId!.trim().isNotEmpty)
          ? card.assigneePersonaId!.trim()
          : 'default';
    }
    return CardResumeTarget(
      personaId: personaId,
      contextId: contextId,
      cwd: normalizedCwd,
      agentHomeDir: normalizedHome,
      stateRootDir: normalizedHome,
    );
  }

  // Mode A (`agentHomeDir == null`): ActorSessionManager persists under `mode_a` in `card.workspaceRoot`.
  return CardResumeTarget(
    personaId: 'mode_a',
    contextId: contextId,
    cwd: normalizedCwd,
    agentHomeDir: null,
    stateRootDir: normalizedCwd,
  );
}
