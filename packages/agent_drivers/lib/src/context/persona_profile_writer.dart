import 'dart:convert';
import 'dart:io';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../audit/file_audit_log_sink.dart';
import '../common/atomic_file_writer.dart';
import '../common/host_path_utils.dart';
import '../common/yaml_frontmatter_parser.dart';

/// Atomic writer and validator for Bot-home persona profiles (`profile.yaml`,
/// `SOUL.md`, `AGENTS.md`, `MEMORY.md`, `WORKSPACE.md`) and archive deletion ([D-1405]).
final class PersonaProfileWriter {
  PersonaProfileWriter({
    SecretRedactor? redactor,
    DateTime Function()? clock,
  })  : redactor = redactor ?? SecretRedactor(),
        _clock = clock ?? DateTime.now;

  final SecretRedactor redactor;
  final DateTime Function() _clock;

  /// Maximum allowed length for a raster image Data URI (~64 KiB decoded) ([D-1405]).
  static const int maxIconDataUriLength = 87384;

  /// Allowed built-in preset icon identifier format (`preset:<name>`).
  static final RegExp presetIconPattern =
      RegExp(r'^preset:[a-z0-9_-]{1,32}$');

  /// Allowed raster image Data URI format (PNG, JPEG, WEBP, GIF; SVG forbidden).
  static final RegExp rasterDataUriIconPattern = RegExp(
    r'^data:image/(png|jpeg|webp|gif);base64,[A-Za-z0-9+/]+=*$',
  );

  /// Reserved persona IDs disallowed for newly created sub-profiles ([D-1405]).
  static const Set<String> reservedPersonaIds = <String>{
    'default',
    'shared',
    'mode_a',
    'system',
    'human',
    'board',
    'group',
    'all',
  };

  /// Validates [icon] according to `[D-1405]`:
  /// - `null` or blank -> normalized to `null`
  /// - Format A: `preset:<name>` matching [presetIconPattern]
  /// - Format B: 1..4 Unicode code points without control chars, `<`, `>`, `"`, `'`, `&`, `:`, `/`
  /// - Format C: raster image Data URI (`png|jpeg|webp|gif`, base64) <= 87,384 chars
  ///
  /// Rejects SVG Data URIs, external URLs, oversized Data URIs, and unsafe characters
  /// with `EINVAL: INVALID_PERSONA_ICON`.
  static SyscallResult<String?> validateIcon(String? icon) {
    if (icon == null) {
      return const SyscallResult<String?>.success(null);
    }
    final trimmed = icon.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<String?>.success(null);
    }

    // Format A: built-in preset icon.
    if (presetIconPattern.hasMatch(trimmed)) {
      return SyscallResult<String?>.success(trimmed);
    }

    // Format C: verified raster Data URI only (no SVG, no external URL).
    if (trimmed.toLowerCase().startsWith('data:')) {
      if (trimmed.length <= maxIconDataUriLength &&
          rasterDataUriIconPattern.hasMatch(trimmed)) {
        return SyscallResult<String?>.success(trimmed);
      }
      return const SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ICON',
          message:
              'Data URI persona icon must be a base64 PNG/JPEG/WEBP/GIF image within 64 KiB (SVG is forbidden).',
          recoverable: true,
        ),
      );
    }

    // Format B: short emoji or initial badge (1..4 code points, safe chars only).
    final runes = trimmed.runes.toList(growable: false);
    if (runes.isNotEmpty && runes.length <= 4) {
      var safe = true;
      for (final codePoint in runes) {
        if (codePoint < 0x20 ||
            codePoint == 0x7F ||
            codePoint == 0x3C || // <
            codePoint == 0x3E || // >
            codePoint == 0x22 || // "
            codePoint == 0x27 || // '
            codePoint == 0x26 || // &
            codePoint == 0x3A || // :
            codePoint == 0x2F || // /
            codePoint == 0x5C) {
          safe = false;
          break;
        }
      }
      if (safe) {
        return SyscallResult<String?>.success(trimmed);
      }
    }

    return const SyscallResult<String?>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_PERSONA_ICON',
        message:
            'Persona icon must be a preset:<name>, a safe 1..4 code-point badge, or a raster Data URI (<= 64 KiB).',
        recoverable: true,
      ),
    );
  }

  /// Checks whether [personaId] (case-insensitive) already exists in [agentHomeDir],
  /// returning the canonical directory/persona name if found or `null` otherwise.
  static String? resolveExistingPersonaIdInBotHome(
    String agentHomeDir,
    String personaId,
  ) {
    final trimmed = personaId.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final lower = trimmed.toLowerCase();
    if (lower == 'default') {
      return 'default';
    }
    final profilesDir = Directory(p.join(agentHomeDir, 'profiles'));
    if (!profilesDir.existsSync()) {
      return null;
    }
    try {
      for (final entity in profilesDir.listSync(followLinks: false)) {
        if (entity is! Directory) {
          continue;
        }
        final name = p.basename(entity.path);
        if (name.toLowerCase() == lower) {
          return name;
        }
      }
    } on FileSystemException {
      return null;
    }
    return null;
  }

  /// Resolves the host directory for [personaId] under [agentHomeDir].
  static String resolvePersonaDir(String agentHomeDir, String personaId) {
    final normHome = HostPathUtils.normalizePath(agentHomeDir.trim());
    if (personaId.trim().toLowerCase() == 'default') {
      return normHome;
    }
    return p.normalize(p.join(normHome, 'profiles', personaId.trim()));
  }

  /// Encodes [manifest] into normalized `profile.yaml` content (LF-normalized, secrets redacted).
  String encodeProfileYaml(PersonaManifest manifest) {
    final buf = StringBuffer();

    String safeStr(String value) =>
        YamlFrontmatterParser.stripBomAndNormalizeNewlines(
          redactor.redactString(value),
        ).replaceAll('\n', ' ').trim();

    if (manifest.displayName != null && manifest.displayName!.trim().isNotEmpty) {
      buf.writeln('display_name: ${jsonEncode(safeStr(manifest.displayName!))}');
    }
    if (manifest.icon != null && manifest.icon!.trim().isNotEmpty) {
      buf.writeln('icon: ${jsonEncode(manifest.icon!.trim())}');
    }
    if (manifest.preferredModel != null &&
        manifest.preferredModel!.trim().isNotEmpty) {
      buf.writeln(
        'preferred_model: ${jsonEncode(safeStr(manifest.preferredModel!))}',
      );
    }
    if (manifest.fallbackModel != null &&
        manifest.fallbackModel!.trim().isNotEmpty) {
      buf.writeln(
        'fallback_model: ${jsonEncode(safeStr(manifest.fallbackModel!))}',
      );
    }
    if (manifest.preferredReasoningEffort != null) {
      buf.writeln(
        'preferred_reasoning_effort: ${jsonEncode(manifest.preferredReasoningEffort!.wireValue)}',
      );
    }
    if (manifest.temperature != null) {
      buf.writeln('temperature: ${manifest.temperature}');
    }
    if (manifest.allowedTools != null) {
      if (manifest.allowedTools!.isEmpty) {
        buf.writeln('allowed_tools: []');
      } else {
        buf.writeln('allowed_tools:');
        for (final tool in manifest.allowedTools!) {
          buf.writeln('  - ${jsonEncode(safeStr(tool))}');
        }
      }
    }
    if (manifest.writableSubpaths != null) {
      if (manifest.writableSubpaths!.isEmpty) {
        buf.writeln('writable_subpaths: []');
      } else {
        buf.writeln('writable_subpaths:');
        for (final sub in manifest.writableSubpaths!) {
          buf.writeln('  - ${jsonEncode(safeStr(sub))}');
        }
      }
    }

    final text = buf.toString();
    return text.isEmpty ? '{}\n' : text;
  }

  /// Builds a default initial `SOUL.md` template for a newly created profile.
  static String buildDefaultSoulMd({
    required String personaId,
    String? displayName,
    String? roleSummary,
  }) {
    final effectiveName =
        (displayName != null && displayName.trim().isNotEmpty)
            ? displayName.trim()
            : personaId;
    final buf = StringBuffer()
      ..writeln('# $effectiveName ($personaId)')
      ..writeln();
    if (roleSummary != null && roleSummary.trim().isNotEmpty) {
      buf
        ..writeln(roleSummary.trim())
        ..writeln();
    } else {
      buf
        ..writeln('You are $effectiveName, a specialized team persona.')
        ..writeln();
    }
    return buf.toString();
  }

  /// Atomically writes `profile.yaml` and any supplied Markdown files
  /// (`SOUL.md`, `AGENTS.md`, `MEMORY.md`, and optional `<agentHomeDir>/WORKSPACE.md`).
  ///
  /// Unspecified Markdown parameters leave existing files untouched.
  Future<SyscallResult<void>> writeProfileFiles({
    required String agentHomeDir,
    required String personaId,
    PersonaManifest? manifest,
    String? soulMd,
    String? agentsMd,
    String? memoryMd,
    String? workspaceMd,
    bool ensureSkillsDir = false,
  }) async {
    if (!ExecutionRoots.isValidPersonaId(personaId)) {
      return SyscallResult<void>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ID',
          message: 'Invalid personaId "$personaId".',
          recoverable: true,
        ),
      );
    }

    if (manifest != null) {
      final iconRes = validateIcon(manifest.icon);
      if (!iconRes.ok) {
        return SyscallResult<void>.failure(iconRes.error!);
      }
      if (manifest.temperature != null &&
          !PersonaManifest.isValidTemperature(manifest.temperature!)) {
        return SyscallResult<void>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PERSONA_MANIFEST',
            message:
                'Field "temperature" (${manifest.temperature}) must be between 0.0 and 2.0.',
            recoverable: true,
          ),
        );
      }
    }

    final normHome = HostPathUtils.normalizePath(agentHomeDir.trim());
    final personaDir = resolvePersonaDir(normHome, personaId);

    try {
      await Directory(personaDir).create(recursive: true);
      if (ensureSkillsDir) {
        await Directory(p.join(personaDir, 'skills')).create(recursive: true);
      }

      if (manifest != null) {
        final yamlContent = encodeProfileYaml(manifest);
        await AtomicFileWriter.writeStringAtomic(
          p.join(personaDir, 'profile.yaml'),
          yamlContent,
        );
      }
      if (soulMd != null) {
        await AtomicFileWriter.writeStringAtomic(
          p.join(personaDir, 'SOUL.md'),
          _sanitizeMarkdown(soulMd),
        );
      }
      if (agentsMd != null) {
        await AtomicFileWriter.writeStringAtomic(
          p.join(personaDir, 'AGENTS.md'),
          _sanitizeMarkdown(agentsMd),
        );
      }
      if (memoryMd != null) {
        await AtomicFileWriter.writeStringAtomic(
          p.join(personaDir, 'MEMORY.md'),
          _sanitizeMarkdown(memoryMd),
        );
      }
      if (workspaceMd != null) {
        await AtomicFileWriter.writeStringAtomic(
          p.join(normHome, 'WORKSPACE.md'),
          _sanitizeMarkdown(workspaceMd),
        );
      }
      return const SyscallResult<void>.success(null);
    } on FileSystemException catch (e) {
      return SyscallResult<void>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'PERSONA_WRITE_FAILED',
          message:
              'Failed to write persona "$personaId" files: ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  /// Safely archives `<agentHomeDir>/profiles/<personaId>` to
  /// `<agentHomeDir>/.agent_os/archived_profiles/<personaId>_<timestamp>` ([D-1405]).
  Future<SyscallResult<String>> archivePersonaDirectory({
    required String agentHomeDir,
    required String personaId,
    DateTime? nowUtc,
  }) async {
    final trimmedId = personaId.trim();
    if (trimmedId.toLowerCase() == 'default') {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'CANNOT_DELETE_DEFAULT_PERSONA',
          message: 'The default persona cannot be deleted.',
          recoverable: true,
        ),
      );
    }
    if (!ExecutionRoots.isValidPersonaId(trimmedId)) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PERSONA_ID',
          message: 'Invalid personaId "$trimmedId".',
          recoverable: true,
        ),
      );
    }

    final normHome = HostPathUtils.normalizePath(agentHomeDir.trim());
    final existingId = resolveExistingPersonaIdInBotHome(normHome, trimmedId);
    if (existingId == null) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message: 'Persona "$trimmedId" does not exist.',
          recoverable: true,
        ),
      );
    }

    final sourceDir = Directory(p.join(normHome, 'profiles', existingId));
    if (!sourceDir.existsSync()) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PERSONA_NOT_FOUND',
          message: 'Persona directory "${sourceDir.path}" does not exist.',
          recoverable: true,
        ),
      );
    }

    try {
      ensureAgentOsGitignoreSync(normHome);
      final archiveRoot = Directory(
        p.join(normHome, '.agent_os', 'archived_profiles'),
      );
      await archiveRoot.create(recursive: true);

      final ts = (nowUtc ?? _clock())
          .toUtc()
          .toIso8601String()
          .replaceAll(RegExp(r'[:.]'), '-');
      var destPath = p.normalize(p.join(archiveRoot.path, '${existingId}_$ts'));
      var suffix = 1;
      while (Directory(destPath).existsSync()) {
        destPath =
            p.normalize(p.join(archiveRoot.path, '${existingId}_${ts}_$suffix'));
        suffix++;
      }

      await sourceDir.rename(destPath);
      return SyscallResult<String>.success(destPath);
    } on FileSystemException catch (e) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'PERSONA_ARCHIVE_FAILED',
          message: 'Failed to archive persona "$existingId": ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  String _sanitizeMarkdown(String raw) {
    final normalized = YamlFrontmatterParser.stripBomAndNormalizeNewlines(
      redactor.redactString(raw),
    );
    if (normalized.isEmpty || normalized.endsWith('\n')) {
      return normalized;
    }
    return '$normalized\n';
  }
}
