/// Execution mode of the FM Agent OS runtime ([D-802]).
enum ExecutionMode {
  /// Mode A: Traditional single-repo CLI / ACP coding agent (`agentHomeDir == null`).
  modeA('mode_a'),

  /// Mode B: Dedicated Bot Home jj repository root default persona (`personaId == 'default'`).
  modeB('mode_b'),

  /// Mode C: Specialized sub-persona under `<agentHomeDir>/profiles/<id>`.
  modeC('mode_c');

  const ExecutionMode(this.wireValue);

  final String wireValue;

  static ExecutionMode? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in ExecutionMode.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Lifecycle phase of an agent session determining VFS ACL and tool exposure ([D-802], [D-804]).
enum SessionRunPhase {
  task('task'),
  retrospective('retrospective'),
  memoryConsolidate('memory_consolidate'),
  bootstrap('bootstrap');

  const SessionRunPhase(this.wireValue);

  final String wireValue;

  static SessionRunPhase? tryParse(String? raw) {
    final normalized = raw?.trim().toLowerCase();
    for (final value in SessionRunPhase.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}

/// Resolved execution roots separating Bot Home, persona directory, and target workspace ([D-802]).
final class ExecutionRoots {
  const ExecutionRoots({
    this.agentHomeDir,
    this.personaId,
    this.personaDir,
    required this.targetWorkspaceDir,
    required this.isTargetDerivedFromAgentHome,
  });

  factory ExecutionRoots.fromJson(Map<String, dynamic> json) {
    final rawTarget = json['targetWorkspaceDir'];
    if (rawTarget is! String || rawTarget.trim().isEmpty) {
      throw const FormatException(
        'ExecutionRoots.targetWorkspaceDir must be a non-empty string.',
      );
    }
    final rawDerived = json['isTargetDerivedFromAgentHome'];
    if (rawDerived is! bool) {
      throw const FormatException(
        'ExecutionRoots.isTargetDerivedFromAgentHome must be a bool.',
      );
    }
    final rawAgentHome = json['agentHomeDir'];
    final rawPersonaId = json['personaId'];
    final rawPersonaDir = json['personaDir'];
    if (rawAgentHome != null && rawAgentHome is! String) {
      throw const FormatException(
        'ExecutionRoots.agentHomeDir must be a string or null.',
      );
    }
    if (rawPersonaId != null && rawPersonaId is! String) {
      throw const FormatException(
        'ExecutionRoots.personaId must be a string or null.',
      );
    }
    if (rawPersonaDir != null && rawPersonaDir is! String) {
      throw const FormatException(
        'ExecutionRoots.personaDir must be a string or null.',
      );
    }

    return ExecutionRoots(
      agentHomeDir: rawAgentHome as String?,
      personaId: rawPersonaId as String?,
      personaDir: rawPersonaDir as String?,
      targetWorkspaceDir: rawTarget,
      isTargetDerivedFromAgentHome: rawDerived,
    );
  }

  /// Allowed persona identifier pattern (`[D-802]` §1.1).
  static final RegExp personaIdPattern =
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$');

  /// Validates that [raw] is a safe persona identifier without path traversal.
  static bool isValidPersonaId(String raw) {
    if (raw.isEmpty || raw == '.' || raw == '..') {
      return false;
    }
    if (raw.contains('/') || raw.contains(r'\') || raw.contains('..')) {
      return false;
    }
    return personaIdPattern.hasMatch(raw);
  }

  final String? agentHomeDir;
  final String? personaId;
  final String? personaDir;
  final String targetWorkspaceDir;
  final bool isTargetDerivedFromAgentHome;

  /// Whether this session runs in Bot mode (Mode B or Mode C).
  bool get isBotMode => agentHomeDir != null;

  /// Effective execution mode derived from [agentHomeDir] and [personaId].
  ExecutionMode get mode {
    if (agentHomeDir == null) {
      return ExecutionMode.modeA;
    }
    return personaId == 'default' ? ExecutionMode.modeB : ExecutionMode.modeC;
  }

  /// Management root for audit logs, session snapshots, Dirty Swap, and I/O spill.
  ///
  /// Uses [agentHomeDir] in Bot mode and [targetWorkspaceDir] in Mode A ([D-803]).
  String get stateRootDir => agentHomeDir ?? targetWorkspaceDir;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'mode': mode.wireValue,
        'agentHomeDir': agentHomeDir,
        'personaId': personaId,
        'personaDir': personaDir,
        'targetWorkspaceDir': targetWorkspaceDir,
        'isTargetDerivedFromAgentHome': isTargetDerivedFromAgentHome,
        'stateRootDir': stateRootDir,
      };

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ExecutionRoots &&
        other.agentHomeDir == agentHomeDir &&
        other.personaId == personaId &&
        other.personaDir == personaDir &&
        other.targetWorkspaceDir == targetWorkspaceDir &&
        other.isTargetDerivedFromAgentHome == isTargetDerivedFromAgentHome;
  }

  @override
  int get hashCode => Object.hash(
        agentHomeDir,
        personaId,
        personaDir,
        targetWorkspaceDir,
        isTargetDerivedFromAgentHome,
      );
}
