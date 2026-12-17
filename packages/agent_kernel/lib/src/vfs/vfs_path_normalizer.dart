/// Pure virtual path normalization and protected-segment inspection for VFS ([D-011], [D-219], [D-1310], [D-1905]).
///
/// This module has zero `dart:io` dependencies to preserve the `E3-1` purity boundary.
library;

/// Resolved virtual and host filesystem path within a `VfsNamespace` ([D-011], [D-219]).
class VfsPathResolution {
  const VfsPathResolution({
    required this.virtualPath,
    required this.hostPath,
    required this.relativeSegments,
    required this.isRoot,
    this.isReadOnly = false,
    this.isSkillsMount = false,
    this.skillName,
  });

  /// Normalized virtual path (`/workspace`, `/workspace/...`, `/skills`, or `/skills/...`, forward slashes).
  final String virtualPath;

  /// Resolved host filesystem path under `workspaceHostRoot` or the mounted skill directory.
  final String hostPath;

  /// Relative path segments beneath `/workspace` or `/skills`.
  final List<String> relativeSegments;

  /// Whether this resolution refers to the virtual mount root itself (`/workspace` or `/skills`).
  final bool isRoot;

  /// Whether this resolved path belongs to a read-only mount (e.g., `/skills`).
  final bool isReadOnly;

  /// Whether this resolved path belongs to the `/skills` virtual mount ([D-219]).
  final bool isSkillsMount;

  /// Matched skill name when [isSkillsMount] is true and a specific skill is addressed.
  final String? skillName;
}

/// Failure classification returned by [VfsPathNormalizer.normalizeVirtualPath] ([D-1310], [D-1905]).
enum VirtualPathFailureKind {
  nulByte,
  empty,
  hostOrUnc,
  outsideMount,
  escapesMount,
  dotDotForbidden,
  invalidWildcard,
}

/// Result of normalizing a raw virtual path ([D-1310], [D-1905]).
final class NormalizedVirtualPath {
  const NormalizedVirtualPath.ok({
    required this.segments,
    required this.virtualPath,
  }) : failureKind = null;

  const NormalizedVirtualPath.fail(this.failureKind)
    : segments = null,
      virtualPath = null;

  final List<String>? segments;
  final String? virtualPath;
  final VirtualPathFailureKind? failureKind;

  bool get ok => failureKind == null;
}

/// Pure virtual path normalizer and protected internal path checker ([D-1310], [D-1905]).
final class VfsPathNormalizer {
  const VfsPathNormalizer._();

  static const String virtualRoot = '/workspace';
  static const String skillsVirtualRoot = '/skills';

  static const Set<String> protectedSegments = <String>{
    '.jj',
    '.git',
    '.agent_os',
  };
  static const String protectedEnvFile = '.env';
  static const String protectedEnvPrefix = '.env.';

  static final RegExp _drivePrefixPattern = RegExp(r'^[a-zA-Z]:');

  /// Returns true if [trimmed] is a host drive-letter path (`C:\...`) or UNC path (`\\server\share` / `//server/share`).
  static bool isHostOrUncPath(String trimmed) =>
      trimmed.startsWith(r'\\') ||
      trimmed.startsWith('//') ||
      _drivePrefixPattern.hasMatch(trimmed);

  /// Strips Windows extended-length path prefixes (`\\?\`, `\??\`, `\\?\UNC\`, `\??\UNC\`).
  static String stripWindowsExtendedLengthPrefix(String resolvedPath) {
    if (resolvedPath.startsWith(r'\\?\UNC\') ||
        resolvedPath.startsWith(r'\??\UNC\')) {
      return '\\\\${resolvedPath.substring(8)}';
    }
    if (resolvedPath.startsWith(r'\\?\') || resolvedPath.startsWith(r'\??\')) {
      return resolvedPath.substring(4);
    }
    return resolvedPath;
  }

  /// Returns true if [segment] matches a protected internal directory or `.env` file.
  static bool isProtectedSegment(String segment) {
    final lower = segment.toLowerCase();
    if (protectedSegments.contains(lower)) {
      return true;
    }
    if (lower == protectedEnvFile || lower.startsWith(protectedEnvPrefix)) {
      return true;
    }
    return false;
  }

  /// Returns the first protected segment found in [segments], or `null` if none.
  static String? findProtectedSegment(Iterable<String> segments) {
    for (final seg in segments) {
      if (isProtectedSegment(seg)) {
        return seg;
      }
    }
    return null;
  }

  /// Returns true if any segment of [relativeSegments] is protected.
  static bool hasProtectedSegment(Iterable<String> relativeSegments) =>
      findProtectedSegment(relativeSegments) != null;

  /// Returns true if a normalized [virtualPath] targets a protected internal path.
  static bool isProtectedVirtualPath(String virtualPath) {
    final normalized = virtualPath.replaceAll('\\', '/');
    if (normalized == virtualRoot) {
      return false;
    }
    final rel = normalized.startsWith('$virtualRoot/')
        ? normalized.substring(virtualRoot.length + 1)
        : normalized;
    final segments = rel.split('/').where((s) => s.isNotEmpty);
    return hasProtectedSegment(segments);
  }

  /// Returns true if a `glob` or `grep` pattern directly targets protected paths (`.jj`, `.git`, `.agent_os`, `.env*`).
  static bool patternReferencesProtectedPath(String rawPattern) {
    final trimmed = rawPattern.trim().replaceAll('\\', '/');
    if (trimmed.isEmpty) {
      return false;
    }
    var rel = trimmed;
    if (rel == virtualRoot || rel.startsWith('$virtualRoot/')) {
      rel = rel.length == virtualRoot.length
          ? ''
          : rel.substring(virtualRoot.length + 1);
    } else if (rel.startsWith('/')) {
      rel = rel.substring(1);
    }
    final segments = rel.split('/').where((s) => s.isNotEmpty && s != '.');
    for (final seg in segments) {
      final lower = seg.toLowerCase();
      if (protectedSegments.contains(lower)) {
        return true;
      }
      if (lower == protectedEnvFile || lower.startsWith(protectedEnvPrefix)) {
        return true;
      }
      if (lower == '.env*' || lower.startsWith('.env*')) {
        return true;
      }
    }
    return false;
  }

  /// Single unified virtual path normalizer shared by lookup, path resolution, and ACL subpath parsing ([D-1310]).
  static NormalizedVirtualPath normalizeVirtualPath(
    String raw, {
    String mountRoot = virtualRoot,
    bool checkHostAndUnc = true,
    bool forbidDotDot = false,
    bool rejectPartialWildcard = false,
  }) {
    if (raw.contains('\x00')) {
      return const NormalizedVirtualPath.fail(VirtualPathFailureKind.nulByte);
    }
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return const NormalizedVirtualPath.fail(VirtualPathFailureKind.empty);
    }
    if (checkHostAndUnc && isHostOrUncPath(trimmed)) {
      return const NormalizedVirtualPath.fail(VirtualPathFailureKind.hostOrUnc);
    }

    final forward = trimmed.replaceAll('\\', '/');
    String relativePart;
    if (forward.startsWith('/')) {
      if (forward == mountRoot || forward == '$mountRoot/') {
        relativePart = '';
      } else if (forward.startsWith('$mountRoot/')) {
        relativePart = forward.substring(mountRoot.length + 1);
      } else {
        return const NormalizedVirtualPath.fail(
          VirtualPathFailureKind.outsideMount,
        );
      }
    } else {
      relativePart = forward;
    }

    final stack = <String>[];
    for (final segment in relativePart.split('/')) {
      if (segment.isEmpty || segment == '.') {
        continue;
      }
      if (segment == '..') {
        if (forbidDotDot) {
          return const NormalizedVirtualPath.fail(
            VirtualPathFailureKind.dotDotForbidden,
          );
        }
        if (stack.isEmpty) {
          return const NormalizedVirtualPath.fail(
            VirtualPathFailureKind.escapesMount,
          );
        }
        stack.removeLast();
        continue;
      }
      if (rejectPartialWildcard && segment.contains('*') && segment != '*') {
        return const NormalizedVirtualPath.fail(
          VirtualPathFailureKind.invalidWildcard,
        );
      }
      stack.add(segment);
    }

    final normalized =
        stack.isEmpty ? mountRoot : '$mountRoot/${stack.join('/')}';
    return NormalizedVirtualPath.ok(
      segments: stack,
      virtualPath: normalized,
    );
  }

  /// Normalizes a virtual path for lookup without rejecting host/UNC prefixes.
  static String? normalizeLookupVirtualPath(String raw) {
    final norm = normalizeVirtualPath(raw, checkHostAndUnc: false);
    return norm.ok ? norm.virtualPath : null;
  }

  /// Splits a normalized `/workspace/...` path into relative segments.
  static List<String> extractVirtualSegments(String normalizedVirtualPath) {
    if (normalizedVirtualPath == virtualRoot ||
        normalizedVirtualPath == '$virtualRoot/') {
      return const <String>[];
    }
    final rel = normalizedVirtualPath.startsWith('$virtualRoot/')
        ? normalizedVirtualPath.substring(virtualRoot.length + 1)
        : normalizedVirtualPath;
    return rel.split('/').where((s) => s.isNotEmpty).toList(growable: false);
  }
}
