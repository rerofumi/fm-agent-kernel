import 'package:agent_kernel/agent_kernel.dart';

/// Pure kernel contract for persona metadata extracted from `profile.yaml` / Frontmatter ([D-805]).
final class PersonaManifest {
  PersonaManifest({
    required this.personaId,
    this.displayName,
    this.icon,
    this.preferredModel,
    this.fallbackModel,
    this.preferredReasoningEffort,
    this.temperature,
    List<String>? allowedTools,
    List<String>? writableSubpaths,
    Map<String, String> fieldSources = const <String, String>{},
  })  : allowedTools = allowedTools == null
            ? null
            : List<String>.unmodifiable(allowedTools),
        writableSubpaths = writableSubpaths == null
            ? null
            : List<String>.unmodifiable(writableSubpaths),
        fieldSources = Map<String, String>.unmodifiable(fieldSources);

  factory PersonaManifest.fromJson(Map<String, dynamic> json) {
    final rawPersonaId = json['personaId'];
    if (rawPersonaId is! String || rawPersonaId.trim().isEmpty) {
      throw const FormatException(
        'PersonaManifest.personaId must be a non-empty string.',
      );
    }

    final parsedEffortResult = ReasoningEffort.parseOptional(
      json['preferredReasoningEffort'],
      fieldName: 'PersonaManifest.preferredReasoningEffort',
    );
    if (parsedEffortResult.isFailure) {
      throw FormatException(
        'INVALID_REASONING_EFFORT: ${parsedEffortResult.error!.message}',
      );
    }

    final rawTemp = json['temperature'];
    double? parsedTemp;
    if (rawTemp != null) {
      if (rawTemp is! num) {
        throw const FormatException(
          'PersonaManifest.temperature must be a number or null.',
        );
      }
      parsedTemp = rawTemp.toDouble();
    }

    List<String>? parseStringList(Object? raw, String fieldName) {
      if (raw == null) {
        return null;
      }
      if (raw is! List) {
        throw FormatException('PersonaManifest.$fieldName must be a list.');
      }
      return raw.map((e) => e.toString()).toList(growable: false);
    }

    final rawSources = json['fieldSources'];
    final sources = <String, String>{};
    if (rawSources is Map) {
      for (final entry in rawSources.entries) {
        sources[entry.key.toString()] = entry.value.toString();
      }
    }

    return PersonaManifest(
      personaId: rawPersonaId,
      displayName: json['displayName'] as String?,
      icon: json['icon'] as String?,
      preferredModel: json['preferredModel'] as String?,
      fallbackModel: json['fallbackModel'] as String?,
      preferredReasoningEffort: parsedEffortResult.value!.effort,
      temperature: parsedTemp,
      allowedTools: parseStringList(json['allowedTools'], 'allowedTools'),
      writableSubpaths: parseStringList(
        json['writableSubpaths'],
        'writableSubpaths',
      ),
      fieldSources: sources,
    );
  }

  /// Validates that [value] is within the allowed temperature range `[0.0, 2.0]`.
  static bool isValidTemperature(double value) =>
      !value.isNaN && value >= 0.0 && value <= 2.0;

  final String personaId;
  final String? displayName;
  final String? icon;
  final String? preferredModel;
  final String? fallbackModel;
  final ReasoningEffort? preferredReasoningEffort;
  final double? temperature;
  final List<String>? allowedTools;
  final List<String>? writableSubpaths;

  /// Attribution map recording which source file supplied each field (`profile.yaml`, `AGENTS.md`, `SOUL.md`).
  final Map<String, String> fieldSources;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'personaId': personaId,
        'displayName': displayName,
        'icon': icon,
        'preferredModel': preferredModel,
        'fallbackModel': fallbackModel,
        if (preferredReasoningEffort != null)
          'preferredReasoningEffort': preferredReasoningEffort!.wireValue,
        'temperature': temperature,
        if (allowedTools != null) 'allowedTools': allowedTools,
        if (writableSubpaths != null) 'writableSubpaths': writableSubpaths,
        'fieldSources': fieldSources,
      };
}
