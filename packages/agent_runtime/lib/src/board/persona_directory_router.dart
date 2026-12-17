import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

/// Default consultation mini-bucket step cap ([D-908] §7.2).
const int defaultConsultMaxStepsPerTurn = 6;

/// Default consultation mini-bucket syscall cap ([D-908] §7.2).
const int defaultConsultMaxSyscallsPerTurn = 24;

/// Default consultation mini-bucket total token cap ([D-908] §7.2).
const int defaultConsultMaxTotalTokens = 16384;

/// Isolated mini-bucket budget configuration for short-lived `sys_ask_persona` sessions ([D-908] §7.2).
///
/// Configured by the host/runtime only; never expandable from LLM tool arguments.
class PersonaConsultBudget {
  const PersonaConsultBudget({
    this.maxStepsPerTurn = defaultConsultMaxStepsPerTurn,
    this.maxSyscallsPerTurn = defaultConsultMaxSyscallsPerTurn,
    this.maxTotalTokens = defaultConsultMaxTotalTokens,
    this.maxUncachedPromptTokens,
    this.maxCostMicroUsd,
    this.maxWallTimeMs = 120000,
  })  : assert(maxStepsPerTurn > 0),
        assert(maxSyscallsPerTurn > 0),
        assert(maxTotalTokens > 0),
        assert(maxUncachedPromptTokens == null || maxUncachedPromptTokens > 0),
        assert(maxCostMicroUsd == null || maxCostMicroUsd > 0),
        assert(maxWallTimeMs > 0);

  final int maxStepsPerTurn;
  final int maxSyscallsPerTurn;
  final int maxTotalTokens;
  final int? maxUncachedPromptTokens;
  final int? maxCostMicroUsd;
  final int maxWallTimeMs;

  /// Converts this mini-bucket into a Ring 0 [ResourceQuota] with `maxChildProcesses: 0`.
  ResourceQuota toResourceQuota() {
    return ResourceQuota(
      maxChildProcesses: 0,
      maxSyscallCountPerTurn: maxSyscallsPerTurn,
      maxTotalTokens: maxTotalTokens,
      maxUncachedPromptTokens: maxUncachedPromptTokens,
      maxCostMicroUsd: maxCostMicroUsd,
      maxWallTimeMs: maxWallTimeMs,
    );
  }
}

/// Event kind emitted for `_fm_agent_os/team_event` collaboration timeline ([D-909], [D-914]).
enum TeamEventKind {
  personaConsultStarted('persona_consult_started'),
  personaConsultCompleted('persona_consult_completed'),
  cardDispatched('card_dispatched'),
  mentionRouted('mention_routed');

  const TeamEventKind(this.wireValue);

  final String wireValue;
}

/// Structured collaboration event carrying unified `{personaId, contextId, runPhase}` actor metadata ([D-914] §6.2).
class TeamEvent {
  TeamEvent({
    required this.kind,
    required this.personaId,
    this.targetPersonaId,
    required this.contextId,
    this.runPhase = 'task',
    required this.summary,
    required this.timestampUtc,
    Map<String, dynamic> details = const <String, dynamic>{},
  }) : details = Map<String, dynamic>.unmodifiable(details);

  final TeamEventKind kind;
  final String personaId;
  final String? targetPersonaId;
  final String contextId;
  final String runPhase;
  final String summary;
  final String timestampUtc;
  final Map<String, dynamic> details;

  Map<String, dynamic> toJson() {
    return <String, dynamic>{
      'eventKind': kind.wireValue,
      'personaId': personaId,
      if (targetPersonaId != null) 'targetPersonaId': targetPersonaId,
      'contextId': contextId,
      'runPhase': runPhase,
      'actor': <String, dynamic>{
        'personaId': personaId,
        'contextId': contextId,
        'runPhase': runPhase,
      },
      'summary': summary,
      'timestampUtc': timestampUtc,
      if (details.isNotEmpty) 'details': details,
    };
  }
}

/// Result of resolving a chat message's target persona and priority ([D-910] §2.2).
class ChatRouteResolution {
  const ChatRouteResolution({
    required this.personaId,
    required this.contextId,
    required this.priority,
    required this.routedByMention,
    required this.effectiveUserInput,
    required this.originalUserInput,
  });

  final String personaId;
  final String contextId;
  final ExecutionPriority priority;
  final bool routedByMention;
  final String effectiveUserInput;
  final String originalUserInput;

  /// Canonical [SessionKey] for the resolved chat route.
  SessionKey get sessionKey => SessionKey(
        personaId: personaId,
        contextId: contextId,
      );
}

final RegExp _leadingMentionPattern = RegExp(
  r'^@([a-zA-Z0-9_-]{1,48})(?:\s+|$)(.*)$',
  dotAll: true,
);

/// Lists all valid persona IDs discovered in [agentHomeDir] (`'default'` plus sorted `profiles/*` directories).
List<String> listPersonaIdsInBotHome(String agentHomeDir) {
  final normalizedHome = p.normalize(p.absolute(agentHomeDir));
  final ids = <String>['default'];
  final profilesDir = Directory(p.join(normalizedHome, 'profiles'));
  if (!profilesDir.existsSync()) {
    return List<String>.unmodifiable(ids);
  }
  final subIds = <String>[];
  try {
    for (final entity in profilesDir.listSync(followLinks: false)) {
      if (entity is! Directory) {
        continue;
      }
      final name = p.basename(entity.path);
      if (name.toLowerCase() != 'default' &&
          ExecutionRoots.isValidPersonaId(name)) {
        subIds.add(name);
      }
    }
  } on FileSystemException {
    return List<String>.unmodifiable(ids);
  }
  subIds.sort();
  ids.addAll(subIds);
  return List<String>.unmodifiable(ids);
}

/// Checks whether [personaId] exists inside [agentHomeDir] (`'default'` or an existing `profiles/<personaId>` directory).
///
/// Returns the canonical directory name if found, or `null` if not found or invalid.
String? resolveExistingPersonaIdInBotHome(
  String agentHomeDir,
  String personaId,
) {
  final trimmed = personaId.trim();
  if (trimmed.isEmpty) {
    return null;
  }
  if (trimmed.toLowerCase() == 'default') {
    return 'default';
  }
  if (!ExecutionRoots.isValidPersonaId(trimmed)) {
    return null;
  }
  final normalizedHome = p.normalize(p.absolute(agentHomeDir));
  final profilesDir = Directory(p.join(normalizedHome, 'profiles'));
  if (!profilesDir.existsSync()) {
    return null;
  }
  final direct = Directory(p.join(profilesDir.path, trimmed));
  if (direct.existsSync()) {
    // On case-insensitive filesystems (Windows), verify the exact canonical directory entry name.
    try {
      for (final entity in profilesDir.listSync(followLinks: false)) {
        if (entity is Directory) {
          final base = p.basename(entity.path);
          if (base.toLowerCase() == trimmed.toLowerCase()) {
            return base;
          }
        }
      }
    } on FileSystemException {
      return trimmed;
    }
    return trimmed;
  }
  return null;
}

/// Returns `true` when [personaId] exists in [agentHomeDir].
bool personaExistsInBotHome(String agentHomeDir, String personaId) =>
    resolveExistingPersonaIdInBotHome(agentHomeDir, personaId) != null;

/// Resolves chat input routing precedence (`[D-910]` §2.2, `[D-901]` §4.1(3)):
///
/// 1. Explicit non-empty [targetPersonaId] (validated against [agentHomeDir]; unknown returns `ENOENT: PERSONA_NOT_FOUND`).
/// 2. Leading `@<personaId>` mention token ONLY when `<personaId>` matches an existing persona in [agentHomeDir].
/// 3. Fallback to `'default'` (Bot Mode) or `'mode_a'` (Mode A).
SyscallResult<ChatRouteResolution> resolveChatTargetPersona({
  required String userInput,
  String? agentHomeDir,
  String? targetPersonaId,
  String? contextId,
}) {
  final effectiveContextId =
      (contextId != null && contextId.trim().isNotEmpty)
          ? contextId.trim()
          : 'chat:main';
  final hasBotHome = agentHomeDir != null && agentHomeDir.trim().isNotEmpty;

  // Priority 1: explicit targetPersonaId.
  if (targetPersonaId != null && targetPersonaId.trim().isNotEmpty) {
    final requested = targetPersonaId.trim();
    if (!hasBotHome) {
      if (requested.toLowerCase() == 'mode_a' ||
          requested.toLowerCase() == 'default') {
        return SyscallResult<ChatRouteResolution>.success(
          ChatRouteResolution(
            personaId: 'mode_a',
            contextId: effectiveContextId,
            priority: ExecutionPriority.high,
            routedByMention: false,
            effectiveUserInput: userInput,
            originalUserInput: userInput,
          ),
        );
      }
      return SyscallResult<ChatRouteResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message:
              'Persona "$requested" is not available because Bot Mode (--bot-home) is not active.',
          recoverable: true,
        ),
      );
    }
    final resolved = resolveExistingPersonaIdInBotHome(agentHomeDir, requested);
    if (resolved == null) {
      return SyscallResult<ChatRouteResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message:
              'Target persona "$requested" does not exist in Bot Home "$agentHomeDir".',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<ChatRouteResolution>.success(
      ChatRouteResolution(
        personaId: resolved,
        contextId: effectiveContextId,
        priority: ExecutionPriority.high,
        routedByMention: false,
        effectiveUserInput: userInput,
        originalUserInput: userInput,
      ),
    );
  }

  // Mode A without explicit targetPersonaId.
  if (!hasBotHome) {
    return SyscallResult<ChatRouteResolution>.success(
      ChatRouteResolution(
        personaId: 'mode_a',
        contextId: effectiveContextId,
        priority: ExecutionPriority.high,
        routedByMention: false,
        effectiveUserInput: userInput,
        originalUserInput: userInput,
      ),
    );
  }

  // Priority 2: leading `@<personaId>` matching an existing persona in Bot Home.
  final trimmedLeft = userInput.trimLeft();
  final match = _leadingMentionPattern.firstMatch(trimmedLeft);
  if (match != null) {
    final candidate = match.group(1)!;
    final resolved = resolveExistingPersonaIdInBotHome(agentHomeDir, candidate);
    if (resolved != null) {
      final remainder = (match.group(2) ?? '').trim();
      return SyscallResult<ChatRouteResolution>.success(
        ChatRouteResolution(
          personaId: resolved,
          contextId: effectiveContextId,
          priority: ExecutionPriority.high,
          routedByMention: true,
          effectiveUserInput: remainder.isNotEmpty ? remainder : userInput,
          originalUserInput: userInput,
        ),
      );
    }
  }

  // Priority 3: root coordinator 'default'.
  return SyscallResult<ChatRouteResolution>.success(
    ChatRouteResolution(
      personaId: 'default',
      contextId: effectiveContextId,
      priority: ExecutionPriority.high,
      routedByMention: false,
      effectiveUserInput: userInput,
      originalUserInput: userInput,
    ),
  );
}
