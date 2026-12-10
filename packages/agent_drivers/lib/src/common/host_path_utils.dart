import 'dart:io';

import 'package:path/path.dart' as p;

/// Host filesystem path normalization, comparison, and symlink resolution helpers ([D-1208]).
final class HostPathUtils {
  const HostPathUtils._();

  /// Strips Windows extended-length path prefixes (`\\?\UNC\`, `\\?\`, `\??\UNC\`, `\??\`).
  static String stripExtendedLengthPrefix(String raw) {
    if (raw.startsWith(r'\\?\UNC\') || raw.startsWith(r'\??\UNC\')) {
      return '\\\\${raw.substring(8)}';
    }
    if (raw.startsWith(r'\\?\') || raw.startsWith(r'\??\')) {
      return raw.substring(4);
    }
    return raw;
  }

  /// Strips any extended-length prefix, optionally resolves relative paths via [p.absolute],
  /// and applies [p.normalize].
  static String normalizePath(String rawPath, {bool makeAbsolute = false}) {
    final stripped = stripExtendedLengthPrefix(rawPath);
    final candidate = makeAbsolute ? p.absolute(stripped) : stripped;
    return p.normalize(candidate);
  }

  /// Resolves symlinks/junctions for [rawPath], strips any Windows `\\?\` prefix,
  /// and normalizes the resulting host path.
  ///
  /// Propagates [FileSystemException] if the path cannot be resolved.
  static String resolveRealPath(String rawPath) {
    final type = FileSystemEntity.typeSync(rawPath, followLinks: true);
    final resolved = type == FileSystemEntityType.directory
        ? Directory(rawPath).resolveSymbolicLinksSync()
        : File(rawPath).resolveSymbolicLinksSync();
    return p.normalize(stripExtendedLengthPrefix(resolved));
  }

  /// Platform-normalized comparison key (lowercased on Windows).
  static String platformKey(String normalizedPath) =>
      Platform.isWindows ? normalizedPath.toLowerCase() : normalizedPath;

  /// Returns `true` if [a] and [b] refer to the same normalized host path on the current OS.
  static bool pathsEqual(String a, String b, {bool makeAbsolute = false}) {
    final normA = normalizePath(a, makeAbsolute: makeAbsolute);
    final normB = normalizePath(b, makeAbsolute: makeAbsolute);
    return platformKey(normA) == platformKey(normB);
  }

  /// Returns `true` if [candidate] is equal to [parentDir] or located inside [parentDir].
  static bool isWithinDirectory(String candidate, String parentDir) {
    final normCandidate = normalizePath(candidate);
    final normParent = normalizePath(parentDir);
    if (pathsEqual(normCandidate, normParent)) {
      return true;
    }
    final prefix = normParent.endsWith(p.separator)
        ? normParent
        : '$normParent${p.separator}';
    return platformKey(normCandidate).startsWith(platformKey(prefix));
  }

  /// If [workspacePath] points inside an isolated Agent OS workspace
  /// (`<mainRepoRoot>/.agent_os/ws/<wsName>[/...]`), returns normalized `<mainRepoRoot>`.
  /// Otherwise returns normalized `p.absolute(workspacePath)` ([D-1502]).
  static String inferMainRepositoryRoot(String workspacePath) {
    final trimmed = workspacePath.trim();
    if (trimmed.isEmpty) {
      return trimmed;
    }
    final normalized = normalizePath(trimmed, makeAbsolute: true);
    final sep = p.separator;
    final marker = '$sep.agent_os${sep}ws$sep';
    final hay = platformKey(normalized);
    final needle = platformKey(marker);
    final idx = hay.indexOf(needle);
    if (idx > 0) {
      return p.normalize(normalized.substring(0, idx));
    }
    // Also handle exact `<mainRepoRoot>/.agent_os/ws` without trailing segment if passed.
    final tailMarker = '$sep.agent_os${sep}ws';
    final tailNeedle = platformKey(tailMarker);
    if (hay.endsWith(tailNeedle) && normalized.length > tailMarker.length) {
      return p.normalize(
        normalized.substring(0, normalized.length - tailMarker.length),
      );
    }
    return normalized;
  }
}
