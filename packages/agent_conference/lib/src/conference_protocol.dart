import 'package:agent_kernel/agent_kernel.dart';

/// Structured multi-persona conference discussion protocols ([D-2706], [D-2707]).
enum ConferenceProtocol {
  /// Legacy `U-01` hybrid `@mention` chaining + round-robin `[PASS]` protocol.
  brainstorm('brainstorm'),

  /// Stage 1 anti-anchoring independent evaluations -> Stage 2 representative synthesis.
  delphi('delphi'),

  /// Deterministic Proponent / Opponent / Adjudicator structured debate.
  debate('debate');

  const ConferenceProtocol(this.wireValue);

  final String wireValue;

  /// Parses an optional protocol wire value.
  ///
  /// - `null` returns [defaultProtocol].
  /// - An already-typed [ConferenceProtocol] is accepted directly.
  /// - Non-strings, empty/whitespace strings, and unknown values fail closed
  ///   with `SyscallError(EINVAL: INVALID_CONFERENCE_PROTOCOL)`.
  static SyscallResult<ConferenceProtocol> parseOptional(
    Object? raw, {
    ConferenceProtocol defaultProtocol = ConferenceProtocol.brainstorm,
  }) {
    if (raw == null) {
      return SyscallResult<ConferenceProtocol>.success(defaultProtocol);
    }
    if (raw is ConferenceProtocol) {
      return SyscallResult<ConferenceProtocol>.success(raw);
    }
    if (raw is! String || raw.trim().isEmpty) {
      return SyscallResult<ConferenceProtocol>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CONFERENCE_PROTOCOL',
          message:
              'Invalid protocol "$raw". Expected one of: brainstorm, delphi, debate.',
          recoverable: true,
        ),
      );
    }
    final normalized = raw.trim().toLowerCase();
    for (final p in values) {
      if (p.wireValue == normalized) {
        return SyscallResult<ConferenceProtocol>.success(p);
      }
    }
    return SyscallResult<ConferenceProtocol>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_CONFERENCE_PROTOCOL',
        message:
            'Unsupported conference protocol "$raw". Expected one of: brainstorm, delphi, debate.',
        recoverable: true,
      ),
    );
  }
}

/// Deterministic role assigned to a participant in [ConferenceProtocol.debate] ([D-2707]).
enum DebateRole {
  soloBalanced('solo_balanced'),
  proponent('proponent'),
  opponent('opponent'),
  adjudicator('adjudicator');

  const DebateRole(this.wireValue);

  final String wireValue;
}

/// Deterministic role assignment result for [ConferenceProtocol.debate] ([D-2707]).
class DebateRoleAssignment {
  const DebateRoleAssignment({
    required this.adjudicator,
    required this.debaters,
    required this.proponents,
    required this.opponents,
    required this.rolesByPersona,
    required this.isSolo,
  });

  final String adjudicator;
  final List<String> debaters;
  final List<String> proponents;
  final List<String> opponents;
  final Map<String, DebateRole> rolesByPersona;
  final bool isSolo;

  DebateRole roleFor(String personaId) {
    final lower = personaId.toLowerCase();
    for (final entry in rolesByPersona.entries) {
      if (entry.key.toLowerCase() == lower) {
        return entry.value;
      }
    }
    return DebateRole.adjudicator;
  }

  /// Resolves deterministic debate roles for 1, 2, 3, or 4+ participants ([D-2707] §2.1).
  static DebateRoleAssignment resolve({
    required List<String> participants,
    required String representativePersonaId,
  }) {
    if (participants.isEmpty) {
      return DebateRoleAssignment(
        adjudicator: representativePersonaId,
        debaters: const <String>[],
        proponents: const <String>[],
        opponents: const <String>[],
        rolesByPersona: <String, DebateRole>{
          representativePersonaId: DebateRole.soloBalanced,
        },
        isSolo: true,
      );
    }

    if (participants.length == 1) {
      final p0 = participants.first;
      final repIsSame =
          representativePersonaId.toLowerCase() == p0.toLowerCase();
      return DebateRoleAssignment(
        adjudicator: representativePersonaId,
        debaters: List<String>.unmodifiable(<String>[p0]),
        proponents: const <String>[],
        opponents: const <String>[],
        rolesByPersona: Map<String, DebateRole>.unmodifiable(<String, DebateRole>{
          p0: DebateRole.soloBalanced,
          if (!repIsSame) representativePersonaId: DebateRole.adjudicator,
        }),
        isSolo: repIsSame,
      );
    }

    if (participants.length == 2) {
      final p0 = participants[0];
      final p1 = participants[1];
      final roles = <String, DebateRole>{
        p0: DebateRole.proponent,
        p1: DebateRole.opponent,
      };
      if (representativePersonaId.toLowerCase() != p0.toLowerCase() &&
          representativePersonaId.toLowerCase() != p1.toLowerCase()) {
        roles[representativePersonaId] = DebateRole.adjudicator;
      }
      return DebateRoleAssignment(
        adjudicator: representativePersonaId,
        debaters: List<String>.unmodifiable(<String>[p0, p1]),
        proponents: List<String>.unmodifiable(<String>[p0]),
        opponents: List<String>.unmodifiable(<String>[p1]),
        rolesByPersona: Map<String, DebateRole>.unmodifiable(roles),
        isSolo: false,
      );
    }

    // 3+ participants: adjudicator = representative, remaining debaters alternate
    // even -> proponent, odd -> opponent.
    final adjudicatorLower = representativePersonaId.toLowerCase();
    final debaters = participants
        .where((id) => id.toLowerCase() != adjudicatorLower)
        .toList(growable: false);
    final proponents = <String>[];
    final opponents = <String>[];
    final roles = <String, DebateRole>{
      representativePersonaId: DebateRole.adjudicator,
    };
    for (var i = 0; i < debaters.length; i++) {
      final persona = debaters[i];
      if (i.isEven) {
        proponents.add(persona);
        roles[persona] = DebateRole.proponent;
      } else {
        opponents.add(persona);
        roles[persona] = DebateRole.opponent;
      }
    }
    return DebateRoleAssignment(
      adjudicator: representativePersonaId,
      debaters: List<String>.unmodifiable(debaters),
      proponents: List<String>.unmodifiable(proponents),
      opponents: List<String>.unmodifiable(opponents),
      rolesByPersona: Map<String, DebateRole>.unmodifiable(roles),
      isSolo: false,
    );
  }
}

/// Host-enforced mini-budget constants for agent-initiated `conference_convene` ([D-2709] §4.2).
abstract final class ConferenceConveneBudget {
  static const int defaultMaxBotTurns = 6;
  static const int minMaxBotTurns = 1;
  static const int maxAllowedBotTurns = 12;

  static const int maxStepsPerTurn = 6;
  static const int maxSyscallsPerTurn = 24;
  static const int maxTotalTokens = 16384;
  static const int maxWallTimeMs = 120000;
  static const int maxChildProcesses = 0;

  static ResourceQuota toTurnResourceQuota() => const ResourceQuota(
        maxChildProcesses: maxChildProcesses,
        maxSyscallCountPerTurn: maxSyscallsPerTurn,
        maxTotalTokens: maxTotalTokens,
        maxWallTimeMs: maxWallTimeMs,
      );
}

/// Resolves the ordered, deduplicated conference participant list ([D-2706] §1.2).
///
/// Priority:
/// 1. [explicitParticipants] (when non-null and non-empty), canonicalized against [allPersonas].
/// 2. [extractedMentions] (when non-empty).
/// 3. Full [allPersonas] list.
List<String> resolveConferenceParticipants({
  required List<String> allPersonas,
  required List<String> extractedMentions,
  List<String>? explicitParticipants,
}) {
  if (explicitParticipants != null && explicitParticipants.isNotEmpty) {
    final canonicalByLower = <String, String>{
      for (final id in allPersonas) id.toLowerCase(): id,
    };
    final seen = <String>{};
    final resolved = <String>[];
    for (final raw in explicitParticipants) {
      final canonical = canonicalByLower[raw.trim().toLowerCase()];
      if (canonical != null && seen.add(canonical.toLowerCase())) {
        resolved.add(canonical);
      }
    }
    if (resolved.isNotEmpty) {
      return List<String>.unmodifiable(resolved);
    }
  }
  if (extractedMentions.isNotEmpty) {
    final seen = <String>{};
    final resolved = <String>[];
    for (final id in extractedMentions) {
      if (seen.add(id.toLowerCase())) {
        resolved.add(id);
      }
    }
    return List<String>.unmodifiable(resolved);
  }
  return List<String>.unmodifiable(allPersonas);
}

/// Resolves the deterministic representative (Synthesizer / Adjudicator) persona ID ([D-2706] §1.2).
///
/// Priority:
/// 1. [defaultResponderPersonaId] if non-empty and exists in [allPersonas] (case-insensitive).
/// 2. `'default'` if present in [participants] (case-insensitive).
/// 3. `participants.first` (falling back to `'default'` if [participants] is empty).
String resolveRepresentativePersonaId({
  required List<String> allPersonas,
  required List<String> participants,
  String? defaultResponderPersonaId,
}) {
  final trimmedDefault = defaultResponderPersonaId?.trim();
  if (trimmedDefault != null && trimmedDefault.isNotEmpty) {
    final lower = trimmedDefault.toLowerCase();
    for (final id in allPersonas) {
      if (id.toLowerCase() == lower) {
        return id;
      }
    }
  }
  for (final id in participants) {
    if (id.toLowerCase() == 'default') {
      return id;
    }
  }
  return participants.isNotEmpty ? participants.first : 'default';
}
