import 'dart:io';

import 'package:path/path.dart' as p;

/// CLI `--mode` option (`auto` | `single` | `bot`) ([D-1601]).
enum CliModeOption {
  auto('auto'),
  single('single'),
  bot('bot');

  const CliModeOption(this.wireValue);

  final String wireValue;

  /// Parses [raw] into a [CliModeOption].
  ///
  /// Throws [FormatException] for unsupported values (callers map to exit code `64`).
  static CliModeOption parse(String? raw) {
    if (raw == null || raw.trim().isEmpty) {
      return CliModeOption.auto;
    }
    switch (raw.trim().toLowerCase()) {
      case 'auto':
        return CliModeOption.auto;
      case 'single':
        return CliModeOption.single;
      case 'bot':
        return CliModeOption.bot;
      default:
        throw FormatException(
          'Invalid --mode "$raw": expected auto, single, or bot.',
        );
    }
  }
}

/// Resolved active CLI mode (`single` | `bot`) ([D-1601]).
enum ResolvedCliMode {
  single('single'),
  bot('bot');

  const ResolvedCliMode(this.wireValue);

  final String wireValue;

  bool get isBotMode => this == ResolvedCliMode.bot;
}

/// Validated workspace and mode resolution result ([D-1601]).
final class ResolvedWorkspaceMode {
  const ResolvedWorkspaceMode({
    required this.cliMode,
    required this.kernelModeWire,
    required this.botHome,
    required this.cwd,
    required this.personaId,
    required this.autoDetectedBotHome,
  });

  /// `single` or `bot`.
  final ResolvedCliMode cliMode;

  /// `'mode_a'` (`botHome == null`), `'mode_b'` (`botHome == cwd`),
  /// or `'mode_c'` (`botHome != cwd`).
  final String kernelModeWire;

  /// Normalized absolute Bot Home path (`null` in Single mode).
  final String? botHome;

  /// Normalized absolute target `.jj` repository root path.
  final String cwd;

  /// Normalized initial persona ID with any leading `@` stripped (`null` if omitted).
  final String? personaId;

  /// `true` only when `--bot-home` was omitted and `botHome` was auto-detected.
  final bool autoDetectedBotHome;

  bool get isBotMode => cliMode.isBotMode;
}

/// Pure-Wire Bot Home auto-detection and `--mode` resolver shared by
/// `AcpCliRunner` and `KanbanCliRunner` ([D-1601], [D-1602]).
///
/// Strictly imports ONLY `dart:io` and `package:path/path.dart` (ZERO engine imports).
final class WorkspaceModeResolver {
  const WorkspaceModeResolver._();

  static final RegExp _validPersonaPattern =
      RegExp(r'^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$');

  /// Compares normalized absolute paths (case-insensitive on Windows, exact on POSIX).
  static bool pathsEqual(String a, String b) {
    final normA = p.normalize(p.absolute(a));
    final normB = p.normalize(p.absolute(b));
    if (Platform.isWindows) {
      return normA.toLowerCase() == normB.toLowerCase();
    }
    return normA == normB;
  }

  /// Returns `true` when [directoryPath] is an existing directory containing `.jj/`.
  static bool isJjRepositoryDirectory(String directoryPath) {
    final trimmed = directoryPath.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final normalized = p.normalize(p.absolute(trimmed));
    return Directory(normalized).existsSync() &&
        Directory(p.join(normalized, '.jj')).existsSync();
  }

  /// Returns `true` when [directoryPath] satisfies [isJjRepositoryDirectory] and
  /// contains `SOUL.md` or `profile.yaml` at its root.
  ///
  /// `AGENTS.md` alone is intentionally excluded because ordinary development
  /// repositories commonly include `AGENTS.md`.
  static bool isBotHomeDirectory(String directoryPath) {
    final trimmed = directoryPath.trim();
    if (trimmed.isEmpty) {
      return false;
    }
    final normalized = p.normalize(p.absolute(trimmed));
    if (!Directory(normalized).existsSync() ||
        !Directory(p.join(normalized, '.jj')).existsSync()) {
      return false;
    }
    return File(p.join(normalized, 'SOUL.md')).existsSync() ||
        File(p.join(normalized, 'profile.yaml')).existsSync();
  }

  /// Strips a single leading `@`, trims whitespace, and validates against
  /// `^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}$`.
  ///
  /// Returns `null` for `null` or empty input. Throws [FormatException] for
  /// malformed tokens (such as `"@"` alone or path traversal characters).
  static String? normalizePersonaToken(String? rawPersona) {
    if (rawPersona == null) {
      return null;
    }
    final trimmed = rawPersona.trim();
    if (trimmed.isEmpty) {
      return null;
    }
    final token =
        trimmed.startsWith('@') ? trimmed.substring(1).trim() : trimmed;
    if (!_validPersonaPattern.hasMatch(token)) {
      throw FormatException(
        'Invalid persona identifier "$rawPersona": expected ^[a-zA-Z0-9][a-zA-Z0-9_-]{0,63}\$.',
      );
    }
    return token;
  }

  /// Compatibility wrapper for `KanbanCliRunner.resolveWorkspacePaths`
  /// (delegates to [resolve] with `rawMode: 'auto'`).
  static ({String? botHome, String cwd}) resolveWorkspacePaths({
    String? rawBotHome,
    String? rawCwd,
    String? currentDirectory,
  }) {
    final resolved = resolve(
      rawMode: 'auto',
      rawBotHome: rawBotHome,
      rawCwd: rawCwd,
      currentDirectory: currentDirectory,
    );
    return (botHome: resolved.botHome, cwd: resolved.cwd);
  }

  /// Validates and resolves `--mode`, `--bot-home`, `--cwd`, `--persona`, and
  /// [currentDirectory] in a single fail-closed pass ([D-1601] §1.3).
  ///
  /// Throws [FormatException] with zero side effects on any invalid or
  /// contradictory input (callers map to exit code `64`).
  static ResolvedWorkspaceMode resolve({
    String? rawMode,
    String? rawBotHome,
    String? rawCwd,
    String? rawPersona,
    String? currentDirectory,
  }) {
    final modeOption = CliModeOption.parse(rawMode);
    final trimmedBotHome = rawBotHome?.trim() ?? '';
    final hasExplicitBotHome = trimmedBotHome.isNotEmpty;
    final personaId = normalizePersonaToken(rawPersona);
    final hasPersona = personaId != null;

    if (modeOption == CliModeOption.single) {
      if (hasExplicitBotHome) {
        throw const FormatException(
          'Cannot combine --mode single with --bot-home.',
        );
      }
      if (hasPersona) {
        throw const FormatException(
          'Cannot combine --mode single with --persona.',
        );
      }
    }

    final trimmedCwd = rawCwd?.trim() ?? '';
    final fallbackDir = p.normalize(
      p.absolute((currentDirectory ?? Directory.current.path).trim()),
    );

    if (modeOption == CliModeOption.single) {
      final normCwd = trimmedCwd.isNotEmpty
          ? p.normalize(p.absolute(trimmedCwd))
          : fallbackDir;
      if (!isJjRepositoryDirectory(normCwd)) {
        throw FormatException(
          'Target --cwd must be an existing .jj repository: $normCwd',
        );
      }
      return ResolvedWorkspaceMode(
        cliMode: ResolvedCliMode.single,
        kernelModeWire: 'mode_a',
        botHome: null,
        cwd: normCwd,
        personaId: null,
        autoDetectedBotHome: false,
      );
    }

    if (hasExplicitBotHome) {
      final normBotHome = p.normalize(p.absolute(trimmedBotHome));
      if (!isJjRepositoryDirectory(normBotHome)) {
        throw FormatException(
          'Target --bot-home must be an existing .jj repository: $normBotHome',
        );
      }
      if (trimmedCwd.isNotEmpty) {
        final normCwd = p.normalize(p.absolute(trimmedCwd));
        if (!isJjRepositoryDirectory(normCwd)) {
          throw FormatException(
            'Target --cwd must be an existing .jj repository: $normCwd',
          );
        }
        final kernelMode =
            pathsEqual(normBotHome, normCwd) ? 'mode_b' : 'mode_c';
        return ResolvedWorkspaceMode(
          cliMode: ResolvedCliMode.bot,
          kernelModeWire: kernelMode,
          botHome: normBotHome,
          cwd: normCwd,
          personaId: personaId,
          autoDetectedBotHome: false,
        );
      }
      return ResolvedWorkspaceMode(
        cliMode: ResolvedCliMode.bot,
        kernelModeWire: 'mode_b',
        botHome: normBotHome,
        cwd: normBotHome,
        personaId: personaId,
        autoDetectedBotHome: false,
      );
    }

    final normCwd = trimmedCwd.isNotEmpty
        ? p.normalize(p.absolute(trimmedCwd))
        : fallbackDir;
    if (!isJjRepositoryDirectory(normCwd)) {
      throw FormatException(
        'Target --cwd must be an existing .jj repository: $normCwd',
      );
    }

    if (isBotHomeDirectory(fallbackDir)) {
      final kernelMode =
          pathsEqual(fallbackDir, normCwd) ? 'mode_b' : 'mode_c';
      return ResolvedWorkspaceMode(
        cliMode: ResolvedCliMode.bot,
        kernelModeWire: kernelMode,
        botHome: fallbackDir,
        cwd: normCwd,
        personaId: personaId,
        autoDetectedBotHome: true,
      );
    }

    if (isBotHomeDirectory(normCwd)) {
      return ResolvedWorkspaceMode(
        cliMode: ResolvedCliMode.bot,
        kernelModeWire: 'mode_b',
        botHome: normCwd,
        cwd: normCwd,
        personaId: personaId,
        autoDetectedBotHome: true,
      );
    }

    if (modeOption == CliModeOption.bot) {
      throw const FormatException(
        'Cannot start in --mode bot: no valid Bot Home (SOUL.md or profile.yaml) was found in the current directory or --cwd. Pass --bot-home <dir>.',
      );
    }

    if (hasPersona) {
      throw const FormatException(
        'Option --persona is only available in Bot mode (launch in a Bot Home repository or pass --bot-home <dir>).',
      );
    }

    return ResolvedWorkspaceMode(
      cliMode: ResolvedCliMode.single,
      kernelModeWire: 'mode_a',
      botHome: null,
      cwd: normCwd,
      personaId: null,
      autoDetectedBotHome: false,
    );
  }
}
