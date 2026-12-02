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
}
