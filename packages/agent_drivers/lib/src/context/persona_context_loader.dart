import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

/// Loaded persona metadata and raw slot inputs for Mode B / C sessions ([D-805]).
final class PersonaContextBundle {
  const PersonaContextBundle({
    this.manifest,
    this.workspaceCommon = const ContextSlotInput(),
    this.personaIdentity = const ContextSlotInput(),
    this.personaRole = const ContextSlotInput(),
    this.episodicMemory = const ContextSlotInput(),
    this.hasSoulMd = false,
  });

  final PersonaManifest? manifest;
  final ContextSlotInput workspaceCommon;
  final ContextSlotInput personaIdentity;
  final ContextSlotInput personaRole;
  final ContextSlotInput episodicMemory;

  /// True when `<personaDir>/SOUL.md` exists on disk (false triggers Bootstrap Phase in Mode B).
  final bool hasSoulMd;
}

/// Loads `profile.yaml`, `WORKSPACE.md`, `SOUL.md`, `AGENTS.md`, and `MEMORY.md` with first-win manifest extraction ([D-805]).
class PersonaContextLoader {
  const PersonaContextLoader();

  /// Loads persona metadata and context slot files for [roots] ([D-805] §4.1).
  ///
  /// Extraction precedence:
  /// 1. `<personaDir>/profile.yaml`
  /// 2. `<personaDir>/AGENTS.md` YAML Frontmatter
  /// 3. `<personaDir>/SOUL.md` YAML Frontmatter
  ///
  /// Invalid YAML syntax, unterminated Frontmatter, or out-of-range/wrong-type fields
  /// fail closed with `EINVAL: INVALID_PERSONA_MANIFEST`.
  SyscallResult<PersonaContextBundle> load(ExecutionRoots roots) {
    if (!roots.isBotMode) {
      return const SyscallResult<PersonaContextBundle>.success(
        PersonaContextBundle(),
      );
    }

    final agentHomeDir = roots.agentHomeDir!;
    final personaDir = roots.personaDir!;
    final personaId = roots.personaId ?? 'default';

    final workspaceMdPath = p.normalize(p.join(agentHomeDir, 'WORKSPACE.md'));
    final soulMdPath = p.normalize(p.join(personaDir, 'SOUL.md'));
    final agentsMdPath = p.normalize(p.join(personaDir, 'AGENTS.md'));
    final memoryMdPath = p.normalize(p.join(personaDir, 'MEMORY.md'));
    final profileYamlPath = p.normalize(p.join(personaDir, 'profile.yaml'));

    final workspaceMd = _readOptionalTextFile(workspaceMdPath);
    if (!workspaceMd.ok) {
      return SyscallResult<PersonaContextBundle>.failure(workspaceMd.error!);
    }
    final soulMd = _readOptionalTextFile(soulMdPath);
    if (!soulMd.ok) {
      return SyscallResult<PersonaContextBundle>.failure(soulMd.error!);
    }
    final agentsMd = _readOptionalTextFile(agentsMdPath);
    if (!agentsMd.ok) {
      return SyscallResult<PersonaContextBundle>.failure(agentsMd.error!);
    }
    final memoryMd = _readOptionalTextFile(memoryMdPath);
    if (!memoryMd.ok) {
      return SyscallResult<PersonaContextBundle>.failure(memoryMd.error!);
    }
    final profileYaml = _readOptionalTextFile(profileYamlPath);
    if (!profileYaml.ok) {
      return SyscallResult<PersonaContextBundle>.failure(profileYaml.error!);
    }

    final sources = <({String label, Map<String, Object?> data})>[];

    // 1. profile.yaml
    if (profileYaml.value != null) {
      final parsed = _parseYamlMap(
        profileYaml.value!,
        sourceLabel: 'profile.yaml',
        sourcePath: profileYamlPath,
      );
      if (!parsed.ok) {
        return SyscallResult<PersonaContextBundle>.failure(parsed.error!);
      }
      sources.add((label: 'profile.yaml', data: parsed.value!));
    }

    // 2. AGENTS.md Frontmatter
    if (agentsMd.value != null) {
      final fm = _extractFrontmatterMap(
        agentsMd.value!,
        sourceLabel: 'AGENTS.md',
        sourcePath: agentsMdPath,
      );
      if (!fm.ok) {
        return SyscallResult<PersonaContextBundle>.failure(fm.error!);
      }
      if (fm.value != null) {
        sources.add((label: 'AGENTS.md', data: fm.value!));
      }
    }

    // 3. SOUL.md Frontmatter
    if (soulMd.value != null) {
      final fm = _extractFrontmatterMap(
        soulMd.value!,
        sourceLabel: 'SOUL.md',
        sourcePath: soulMdPath,
      );
      if (!fm.ok) {
        return SyscallResult<PersonaContextBundle>.failure(fm.error!);
      }
      if (fm.value != null) {
        sources.add((label: 'SOUL.md', data: fm.value!));
      }
    }

    final manifestRes = _mergeFirstWinManifest(
      personaId: personaId,
      sources: sources,
    );
    if (!manifestRes.ok) {
      return SyscallResult<PersonaContextBundle>.failure(manifestRes.error!);
    }

    return SyscallResult<PersonaContextBundle>.success(
      PersonaContextBundle(
        manifest: manifestRes.value!,
        workspaceCommon: workspaceMd.value != null
            ? ContextSlotInput(
                content: workspaceMd.value,
                sourcePath: workspaceMdPath,
              )
            : const ContextSlotInput(),
        personaIdentity: soulMd.value != null
            ? ContextSlotInput(
                content: soulMd.value,
                sourcePath: soulMdPath,
              )
            : const ContextSlotInput(),
        personaRole: agentsMd.value != null
            ? ContextSlotInput(
                content: agentsMd.value,
                sourcePath: agentsMdPath,
              )
            : const ContextSlotInput(),
        episodicMemory: memoryMd.value != null
            ? ContextSlotInput(
                content: memoryMd.value,
                sourcePath: memoryMdPath,
              )
            : const ContextSlotInput(),
        hasSoulMd: soulMd.value != null,
      ),
    );
  }

  static SyscallResult<String?> _readOptionalTextFile(String filePath) {
    final file = File(filePath);
    if (!file.existsSync()) {
      return const SyscallResult<String?>.success(null);
    }
    try {
      return SyscallResult<String?>.success(file.readAsStringSync());
    } on FileSystemException catch (e) {
      return SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'PERSONA_FILE_READ_FAILED',
          message: 'Failed to read "$filePath": ${e.message}',
          recoverable: false,
        ),
      );
    }
  }

  static SyscallResult<Map<String, Object?>> _parseYamlMap(
    String rawYaml, {
    required String sourceLabel,
    required String sourcePath,
  }) {
    final cleaned = _stripBom(rawYaml);
    if (cleaned.trim().isEmpty) {
      return const SyscallResult<Map<String, Object?>>.success(
        <String, Object?>{},
      );
    }
    final Object? decoded;
    try {
      decoded = loadYaml(cleaned);
    } on YamlException catch (e) {
      return SyscallResult<Map<String, Object?>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_MANIFEST',
          message:
              'Invalid YAML syntax in $sourceLabel ($sourcePath): ${e.message}',
          recoverable: true,
        ),
      );
    } catch (e) {
      return SyscallResult<Map<String, Object?>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_MANIFEST',
          message: 'Failed to parse YAML in $sourceLabel ($sourcePath): $e',
          recoverable: true,
        ),
      );
    }

    if (decoded == null) {
      return const SyscallResult<Map<String, Object?>>.success(
        <String, Object?>{},
      );
    }
    if (decoded is! YamlMap) {
      return SyscallResult<Map<String, Object?>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_MANIFEST',
          message: 'Root of $sourceLabel ($sourcePath) must be a YAML mapping.',
          recoverable: true,
        ),
      );
    }

    return SyscallResult<Map<String, Object?>>.success(_yamlMapToDart(decoded));
  }

  static SyscallResult<Map<String, Object?>?> _extractFrontmatterMap(
    String rawMarkdown, {
    required String sourceLabel,
    required String sourcePath,
  }) {
    final normalized =
        _stripBom(rawMarkdown).replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    final lines = normalized.split('\n');
    if (lines.isEmpty || lines.first.trim() != '---') {
      return const SyscallResult<Map<String, Object?>?>.success(null);
    }

    var closingIndex = -1;
    for (var i = 1; i < lines.length; i++) {
      final trimmed = lines[i].trim();
      if (trimmed == '---' || trimmed == '...') {
        closingIndex = i;
        break;
      }
    }

    if (closingIndex < 0) {
      return SyscallResult<Map<String, Object?>?>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_MANIFEST',
          message:
              'Unterminated YAML Frontmatter in $sourceLabel ($sourcePath).',
          recoverable: true,
        ),
      );
    }

    final fmBody = lines.sublist(1, closingIndex).join('\n');
    final parsed = _parseYamlMap(
      fmBody,
      sourceLabel: '$sourceLabel Frontmatter',
      sourcePath: sourcePath,
    );
    if (!parsed.ok) {
      return SyscallResult<Map<String, Object?>?>.failure(parsed.error!);
    }
    return SyscallResult<Map<String, Object?>?>.success(parsed.value);
  }

  static SyscallResult<PersonaManifest> _mergeFirstWinManifest({
    required String personaId,
    required List<({String label, Map<String, Object?> data})> sources,
  }) {
    String? displayName;
    String? preferredModel;
    String? fallbackModel;
    ReasoningEffort? preferredReasoningEffort;
    var preferredReasoningEffortResolved = false;
    double? temperature;
    List<String>? allowedTools;
    List<String>? writableSubpaths;
    final fieldSources = <String, String>{};

    for (final source in sources) {
      final map = source.data;
      final label = source.label;

      final dn = _extractOptionalString(
        map,
        keys: const <String>['displayName', 'display_name'],
        canonicalField: 'displayName',
        sourceLabel: label,
      );
      if (!dn.ok) {
        return SyscallResult<PersonaManifest>.failure(dn.error!);
      }
      if (displayName == null && dn.value != null) {
        displayName = dn.value;
        fieldSources['displayName'] = label;
      }

      final pm = _extractOptionalString(
        map,
        keys: const <String>['preferredModel', 'preferred_model'],
        canonicalField: 'preferredModel',
        sourceLabel: label,
      );
      if (!pm.ok) {
        return SyscallResult<PersonaManifest>.failure(pm.error!);
      }
      if (preferredModel == null && pm.value != null) {
        preferredModel = pm.value;
        fieldSources['preferredModel'] = label;
      }

      final fm = _extractOptionalString(
        map,
        keys: const <String>['fallbackModel', 'fallback_model'],
        canonicalField: 'fallbackModel',
        sourceLabel: label,
      );
      if (!fm.ok) {
        return SyscallResult<PersonaManifest>.failure(fm.error!);
      }
      if (fallbackModel == null && fm.value != null) {
        fallbackModel = fm.value;
        fieldSources['fallbackModel'] = label;
      }

      final effort = _extractOptionalReasoningEffort(
        map,
        sourceLabel: label,
      );
      if (!effort.ok) {
        return SyscallResult<PersonaManifest>.failure(effort.error!);
      }
      final parsedEffort = effort.value!;
      if (!preferredReasoningEffortResolved) {
        if (parsedEffort.isExplicitDefault) {
          preferredReasoningEffort = null;
          preferredReasoningEffortResolved = true;
        } else if (parsedEffort.kind == ReasoningEffortParseKind.value) {
          preferredReasoningEffort = parsedEffort.effort;
          preferredReasoningEffortResolved = true;
          fieldSources['preferredReasoningEffort'] = label;
        }
      }

      final temp = _extractOptionalTemperature(
        map,
        sourceLabel: label,
      );
      if (!temp.ok) {
        return SyscallResult<PersonaManifest>.failure(temp.error!);
      }
      if (temperature == null && temp.value != null) {
        temperature = temp.value;
        fieldSources['temperature'] = label;
      }

      final tools = _extractOptionalStringList(
        map,
        keys: const <String>['allowedTools', 'allowed_tools'],
        canonicalField: 'allowedTools',
        sourceLabel: label,
      );
      if (!tools.ok) {
        return SyscallResult<PersonaManifest>.failure(tools.error!);
      }
      if (allowedTools == null && tools.value != null) {
        allowedTools = tools.value;
        fieldSources['allowedTools'] = label;
      }

      final writable = _extractOptionalStringList(
        map,
        keys: const <String>['writableSubpaths', 'writable_subpaths'],
        canonicalField: 'writableSubpaths',
        sourceLabel: label,
      );
      if (!writable.ok) {
        return SyscallResult<PersonaManifest>.failure(writable.error!);
      }
      if (writableSubpaths == null && writable.value != null) {
        writableSubpaths = writable.value;
        fieldSources['writableSubpaths'] = label;
      }
    }

    return SyscallResult<PersonaManifest>.success(
      PersonaManifest(
        personaId: personaId,
        displayName: displayName,
        preferredModel: preferredModel,
        fallbackModel: fallbackModel,
        preferredReasoningEffort: preferredReasoningEffort,
        temperature: temperature,
        allowedTools: allowedTools,
        writableSubpaths: writableSubpaths,
        fieldSources: fieldSources,
      ),
    );
  }

  static SyscallResult<ReasoningEffortParseResult>
      _extractOptionalReasoningEffort(
    Map<String, Object?> map, {
    required String sourceLabel,
  }) {
    const keys = <String>[
      'preferredReasoningEffort',
      'preferred_reasoning_effort',
    ];
    ReasoningEffortParseResult firstMatch =
        const ReasoningEffortParseResult.omitted();
    var resolved = false;
    for (final key in keys) {
      if (!map.containsKey(key)) {
        continue;
      }
      final parsed = ReasoningEffort.parseOptional(
        map[key],
        fieldName: 'preferredReasoningEffort',
      );
      if (!parsed.ok) {
        return SyscallResult<ReasoningEffortParseResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_MANIFEST',
            message:
                'Field "preferredReasoningEffort" in $sourceLabel is invalid: ${parsed.error!.message}',
            recoverable: true,
            hint: parsed.error!.hint,
          ),
        );
      }
      if (!resolved && !parsed.value!.isOmitted) {
        firstMatch = parsed.value!;
        resolved = true;
      }
    }
    return SyscallResult<ReasoningEffortParseResult>.success(firstMatch);
  }

  static SyscallResult<String?> _extractOptionalString(
    Map<String, Object?> map, {
    required List<String> keys,
    required String canonicalField,
    required String sourceLabel,
  }) {
    for (final key in keys) {
      if (!map.containsKey(key)) {
        continue;
      }
      final raw = map[key];
      if (raw == null) {
        continue;
      }
      if (raw is! String) {
        return SyscallResult<String?>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_MANIFEST',
            message:
                'Field "$canonicalField" in $sourceLabel must be a string.',
            recoverable: true,
          ),
        );
      }
      final trimmed = raw.trim();
      if (trimmed.isNotEmpty) {
        return SyscallResult<String?>.success(trimmed);
      }
    }
    return const SyscallResult<String?>.success(null);
  }

  static SyscallResult<double?> _extractOptionalTemperature(
    Map<String, Object?> map, {
    required String sourceLabel,
  }) {
    if (!map.containsKey('temperature')) {
      return const SyscallResult<double?>.success(null);
    }
    final raw = map['temperature'];
    if (raw == null) {
      return const SyscallResult<double?>.success(null);
    }
    if (raw is! num) {
      return SyscallResult<double?>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_MANIFEST',
          message: 'Field "temperature" in $sourceLabel must be a number.',
          recoverable: true,
        ),
      );
    }
    final value = raw.toDouble();
    if (!PersonaManifest.isValidTemperature(value)) {
      return SyscallResult<double?>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_MANIFEST',
          message:
              'Field "temperature" ($value) in $sourceLabel must be between 0.0 and 2.0.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<double?>.success(value);
  }

  static SyscallResult<List<String>?> _extractOptionalStringList(
    Map<String, Object?> map, {
    required List<String> keys,
    required String canonicalField,
    required String sourceLabel,
  }) {
    for (final key in keys) {
      if (!map.containsKey(key)) {
        continue;
      }
      final raw = map[key];
      if (raw == null) {
        continue;
      }
      if (raw is! List) {
        return SyscallResult<List<String>?>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_MANIFEST',
            message:
                'Field "$canonicalField" in $sourceLabel must be a list of strings.',
            recoverable: true,
          ),
        );
      }
      final out = <String>[];
      for (var i = 0; i < raw.length; i++) {
        final item = raw[i];
        if (item is! String) {
          return SyscallResult<List<String>?>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PERSONA_MANIFEST',
              message:
                  'Entry "$canonicalField[$i]" in $sourceLabel must be a string.',
              recoverable: true,
            ),
          );
        }
        final trimmed = item.trim();
        if (trimmed.isEmpty) {
          return SyscallResult<List<String>?>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PERSONA_MANIFEST',
              message:
                  'Entry "$canonicalField[$i]" in $sourceLabel must not be empty.',
              recoverable: true,
            ),
          );
        }
        out.add(trimmed);
      }
      return SyscallResult<List<String>?>.success(
        List<String>.unmodifiable(out),
      );
    }
    return const SyscallResult<List<String>?>.success(null);
  }

  static Map<String, Object?> _yamlMapToDart(YamlMap yamlMap) {
    final result = <String, Object?>{};
    for (final entry in yamlMap.entries) {
      result[entry.key.toString()] = _yamlValueToDart(entry.value);
    }
    return result;
  }

  static Object? _yamlValueToDart(Object? value) {
    if (value is YamlMap) {
      return _yamlMapToDart(value);
    }
    if (value is YamlList) {
      return value.map(_yamlValueToDart).toList(growable: false);
    }
    return value;
  }

  static String _stripBom(String raw) =>
      raw.startsWith('\uFEFF') ? raw.substring(1) : raw;
}
