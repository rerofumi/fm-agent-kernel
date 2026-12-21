import 'package:agent_kernel/agent_kernel.dart';

/// In-memory record of a skill activated via `sys_skill_read` during a Run ([D-806] §5.4).
class ActivatedSkillRecord {
  const ActivatedSkillRecord({
    required this.name,
    required this.version,
    required this.sha256,
    required this.maturity,
    required this.scope,
    required this.activatedAtUtc,
  });

  final String name;
  final int version;
  final String sha256;
  final SkillMaturity maturity;
  final SkillScope scope;
  final String activatedAtUtc;

  factory ActivatedSkillRecord.fromJson(Map<String, dynamic> json) {
    final name = (json['name'] as String?) ?? '';
    final version = (json['version'] as num?)?.toInt() ?? 1;
    final sha256 = (json['sha256'] as String?) ?? '';
    final rawMaturity = json['maturity'] as String?;
    final maturity =
        SkillMaturity.tryParse(rawMaturity) ?? SkillMaturity.verified;
    final rawScope = json['scope'] as String?;
    final scope =
        SkillUsageTrackerHook._parseScope(rawScope) ?? SkillScope.project;
    final activatedAtUtc = (json['activatedAtUtc'] as String?) ?? '';
    return ActivatedSkillRecord(
      name: name,
      version: version,
      sha256: sha256,
      maturity: maturity,
      scope: scope,
      activatedAtUtc: activatedAtUtc,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'version': version,
        'sha256': sha256,
        'maturity': maturity.wireValue,
        'scope': scope.wireValue,
        'activatedAtUtc': activatedAtUtc,
      };
}

/// Stage 6 hook observing successful `sys_skill_read` syscalls and recording activated skills in memory ([D-806] §5.4).
///
/// Performs zero disk writes during a Run; downstream EventBus subscribers
/// consume [activatedSkills] after turn completion.
class SkillUsageTrackerHook extends BaseSyscallHook {
  SkillUsageTrackerHook({
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  final DateTime Function() _clock;
  final Map<String, ActivatedSkillRecord> _activatedByKey =
      <String, ActivatedSkillRecord>{};
  final Map<String, ActivatedSkillRecord> _turnActivatedByKey =
      <String, ActivatedSkillRecord>{};

  @override
  String get name => 'skill_usage_tracker';

  /// All distinct skills activated during this session (deduplicated by lowercased skill name).
  List<ActivatedSkillRecord> get activatedSkills =>
      List<ActivatedSkillRecord>.unmodifiable(_activatedByKey.values);

  /// Distinct skills activated since the last [consumeTurnActivatedSkills] call.
  List<ActivatedSkillRecord> get currentTurnActivatedSkills =>
      List<ActivatedSkillRecord>.unmodifiable(_turnActivatedByKey.values);

  /// Returns and clears the current turn's activated skill records.
  List<ActivatedSkillRecord> consumeTurnActivatedSkills() {
    final snapshot = List<ActivatedSkillRecord>.unmodifiable(
      _turnActivatedByKey.values,
    );
    _turnActivatedByKey.clear();
    return snapshot;
  }

  /// Clears all recorded activations (session and current turn).
  void clear() {
    _activatedByKey.clear();
    _turnActivatedByKey.clear();
  }

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (context.syscallName != 'sys_skill_read' ||
        !result.ok ||
        result.value == null) {
      return;
    }

    final payload = result.value!;
    final rawName =
        (payload['name'] as String?) ?? (context.args['name'] as String?);
    if (rawName == null || rawName.trim().isEmpty) {
      return;
    }
    final skillName = rawName.trim();
    final key = skillName.toLowerCase();

    final manifest = context.namespace?.skillsMount?.lookup(skillName);
    final sha256 = (payload['sha256'] as String?)?.trim() ??
        manifest?.snapshotSha256 ??
        '';
    final version =
        (payload['version'] as num?)?.toInt() ?? manifest?.version ?? 1;
    final rawMaturity = payload['maturity'] as String?;
    final maturity = (rawMaturity != null
            ? SkillMaturity.tryParse(rawMaturity)
            : null) ??
        manifest?.maturity ??
        SkillMaturity.verified;
    final rawScope = payload['scope'] as String?;
    final scope = _parseScope(rawScope) ?? manifest?.scope ?? SkillScope.project;

    final record = ActivatedSkillRecord(
      name: manifest?.name ?? skillName,
      version: version,
      sha256: sha256,
      maturity: maturity,
      scope: scope,
      activatedAtUtc: _clock().toUtc().toIso8601String(),
    );

    _activatedByKey[key] = record;
    _turnActivatedByKey[key] = record;
  }

  static SkillScope? _parseScope(String? raw) {
    if (raw == null) {
      return null;
    }
    final normalized = raw.trim().toLowerCase();
    for (final value in SkillScope.values) {
      if (value.wireValue == normalized) {
        return value;
      }
    }
    return null;
  }
}
