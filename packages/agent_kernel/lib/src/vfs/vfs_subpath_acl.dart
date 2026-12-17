/// Pure subpath ACL evaluation and monotonic child derivation for VFS ([D-213], [D-804], [D-904], [D-1310], [D-1905]).
///
/// This module has zero `dart:io` dependencies; OS case sensitivity is injected via [caseInsensitive].
library;

import '../syscall_error.dart';
import 'vfs_path_normalizer.dart';

/// Immutable multi-layer `/workspace` subpath ACL ([D-213], [D-804], [D-904], [D-1905]).
final class VfsSubpathAcl {
  const VfsSubpathAcl({
    required this.allowedWorkspaceSubpaths,
    required this.deniedSubpaths,
    required this.readOnlySubpaths,
    required this.readOnlyExceptionSubpaths,
    required this.caseInsensitive,
  });

  const VfsSubpathAcl.empty({required this.caseInsensitive})
    : allowedWorkspaceSubpaths = null,
      deniedSubpaths = const <String>[],
      readOnlySubpaths = const <String>[],
      readOnlyExceptionSubpaths = const <String>[];

  /// Builds a normalized [VfsSubpathAcl] from raw subpath iterables, throwing [ArgumentError] on invalid entries.
  factory VfsSubpathAcl.fromRaw({
    Iterable<String>? allowedWorkspaceSubpaths,
    Iterable<String> deniedSubpaths = const <String>[],
    Iterable<String> readOnlySubpaths = const <String>[],
    Iterable<String> readOnlyExceptionSubpaths = const <String>[],
    required bool caseInsensitive,
  }) {
    return VfsSubpathAcl(
      allowedWorkspaceSubpaths: normalizeSubpathListOrThrow(
        allowedWorkspaceSubpaths,
        'allowedWorkspaceSubpaths',
      ),
      deniedSubpaths:
          normalizeSubpathListOrThrow(deniedSubpaths, 'deniedSubpaths') ??
          const <String>[],
      readOnlySubpaths:
          normalizeSubpathListOrThrow(readOnlySubpaths, 'readOnlySubpaths') ??
          const <String>[],
      readOnlyExceptionSubpaths:
          normalizeSubpathPatternListOrThrow(
            readOnlyExceptionSubpaths,
            'readOnlyExceptionSubpaths',
          ) ??
          const <String>[],
      caseInsensitive: caseInsensitive,
    );
  }

  final List<String>? allowedWorkspaceSubpaths;
  final List<String> deniedSubpaths;
  final List<String> readOnlySubpaths;
  final List<String> readOnlyExceptionSubpaths;
  final bool caseInsensitive;

  /// Returns true if a normalized [virtualPath] lies within [deniedSubpaths] ([D-804]).
  bool isDeniedVirtualPath(String virtualPath) {
    if (deniedSubpaths.isEmpty) {
      return false;
    }
    final normalized = VfsPathNormalizer.normalizeLookupVirtualPath(
      virtualPath,
    );
    if (normalized == null) {
      return false;
    }
    return isPathWithinSubpaths(normalized, deniedSubpaths);
  }

  /// Returns true if a normalized [virtualPath] lies within [readOnlySubpaths]
  /// and is not exempted by [readOnlyExceptionSubpaths] ([D-804], [D-904]).
  bool isReadOnlyVirtualPath(String virtualPath) {
    if (readOnlySubpaths.isEmpty) {
      return false;
    }
    final normalized = VfsPathNormalizer.normalizeLookupVirtualPath(
      virtualPath,
    );
    if (normalized == null) {
      return false;
    }
    return isReadOnlyNormalizedPath(normalized);
  }

  /// Returns true if [normalizedVirtualPath] is read-only under this ACL.
  bool isReadOnlyNormalizedPath(String normalizedVirtualPath) =>
      readOnlySubpaths.isNotEmpty &&
      isPathWithinSubpaths(normalizedVirtualPath, readOnlySubpaths) &&
      !isPathWithinPatterns(normalizedVirtualPath, readOnlyExceptionSubpaths);

  /// Returns true if a `glob` or `grep` pattern directly targets [deniedSubpaths] ([D-804]).
  bool isDeniedPattern(
    String rawPattern, {
    String baseVirtualPath = VfsPathNormalizer.virtualRoot,
  }) {
    if (deniedSubpaths.isEmpty) {
      return false;
    }
    final normalizedBase =
        VfsPathNormalizer.normalizeLookupVirtualPath(baseVirtualPath) ??
        VfsPathNormalizer.virtualRoot;
    if (isPathWithinSubpaths(normalizedBase, deniedSubpaths)) {
      return true;
    }

    final trimmed = rawPattern.trim().replaceAll('\\', '/');
    if (trimmed.isEmpty) {
      return false;
    }

    final wildcardIdx = trimmed.indexOf(RegExp(r'[*?\[\{]'));
    String deterministicPrefix;
    if (wildcardIdx == -1) {
      deterministicPrefix = trimmed;
    } else if (wildcardIdx == 0) {
      deterministicPrefix = '';
    } else if (trimmed[wildcardIdx - 1] == '/') {
      deterministicPrefix = trimmed.substring(0, wildcardIdx - 1);
    } else {
      final lastSlash = trimmed.lastIndexOf('/', wildcardIdx - 1);
      deterministicPrefix =
          lastSlash == -1 ? '' : trimmed.substring(0, lastSlash);
    }

    if (deterministicPrefix.isEmpty) {
      return false;
    }

    final combined =
        deterministicPrefix == VfsPathNormalizer.virtualRoot ||
            deterministicPrefix.startsWith('${VfsPathNormalizer.virtualRoot}/')
        ? deterministicPrefix
        : deterministicPrefix.startsWith('/')
            ? '${VfsPathNormalizer.virtualRoot}$deterministicPrefix'
            : '$normalizedBase/$deterministicPrefix';

    final normalizedCandidate = VfsPathNormalizer.normalizeLookupVirtualPath(
      combined,
    );
    if (normalizedCandidate == null) {
      return false;
    }
    return isPathWithinSubpaths(normalizedCandidate, deniedSubpaths);
  }

  /// Evaluates the 3-layer `/workspace` ACL in [D-804] / [D-904] order:
  /// 1. `deniedSubpaths` (read & write), 2. `readOnlySubpaths` minus `readOnlyExceptionSubpaths` (write),
  /// 3. `allowedWorkspaceSubpaths` ([D-1310]).
  ({SyscallError? error, bool isReadOnly}) evaluateWorkspaceAccess({
    required String rawPath,
    required String virtualPath,
    required bool forWrite,
    required bool isResolvedTarget,
  }) {
    if (deniedSubpaths.isNotEmpty &&
        isPathWithinSubpaths(virtualPath, deniedSubpaths)) {
      return (
        error: SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'PROTECTED_PERSONA_PATH',
          message: isResolvedTarget
              ? 'Resolved target of "$rawPath" ($virtualPath) points to a protected persona path.'
              : 'Access to protected persona path "$rawPath" ($virtualPath) is denied.',
          recoverable: true,
          details: <String, dynamic>{'virtualPath': virtualPath},
        ),
        isReadOnly: false,
      );
    }

    final isReadOnly = isReadOnlyNormalizedPath(virtualPath);
    if (isReadOnly && forWrite) {
      return (
        error: SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'READ_ONLY_SUBPATH',
          message: isResolvedTarget
              ? 'Resolved target of "$rawPath" ($virtualPath) is read-only.'
              : 'Write access to read-only path "$rawPath" ($virtualPath) is denied.',
          recoverable: true,
          details: <String, dynamic>{'virtualPath': virtualPath},
        ),
        isReadOnly: true,
      );
    }

    if (allowedWorkspaceSubpaths != null &&
        !isPathWithinSubpaths(virtualPath, allowedWorkspaceSubpaths!)) {
      return (
        error: SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'OUT_OF_ALLOWED_SUBPATH',
          message: isResolvedTarget
              ? 'Resolved target of "$rawPath" ($virtualPath) escapes allowed workspace subpaths.'
              : 'Path "$rawPath" ($virtualPath) is outside allowed workspace subpaths (${allowedWorkspaceSubpaths!.join(', ')}).',
          recoverable: true,
          details: isResolvedTarget
              ? null
              : <String, dynamic>{
                  'virtualPath': virtualPath,
                  'allowedSubpaths': allowedWorkspaceSubpaths,
                },
        ),
        isReadOnly: isReadOnly,
      );
    }

    return (error: null, isReadOnly: isReadOnly);
  }

  /// Derives a monotonically attenuated child [VfsSubpathAcl] ([D-213], [D-804], [D-904]).
  SyscallResult<VfsSubpathAcl> deriveForChild({
    required bool isWorkspaceMounted,
    Iterable<String>? allowedSubpaths,
    Iterable<String>? additionalDeniedSubpaths,
    Iterable<String>? additionalReadOnlySubpaths,
    Iterable<String>? readOnlyExceptionSubpaths,
  }) {
    final mergedDeniedResult = _mergeAdditionalSubpaths(
      deniedSubpaths,
      additionalDeniedSubpaths,
    );
    if (!mergedDeniedResult.ok) {
      return SyscallResult<VfsSubpathAcl>.failure(mergedDeniedResult.error!);
    }
    final mergedReadOnlyResult = _mergeAdditionalSubpaths(
      readOnlySubpaths,
      additionalReadOnlySubpaths,
    );
    if (!mergedReadOnlyResult.ok) {
      return SyscallResult<VfsSubpathAcl>.failure(mergedReadOnlyResult.error!);
    }
    final mergedDenied = mergedDeniedResult.value!;
    final mergedReadOnly = mergedReadOnlyResult.value!;

    final List<String> childReadOnlyExceptions;
    if (readOnlyExceptionSubpaths == null) {
      childReadOnlyExceptions = this.readOnlyExceptionSubpaths;
    } else {
      final narrowed = <String>[];
      for (final raw in readOnlyExceptionSubpaths) {
        final normRes = normalizeVirtualSubpathPattern(raw);
        if (!normRes.ok) {
          return SyscallResult<VfsSubpathAcl>.failure(normRes.error!);
        }
        final candidate = normRes.value!;
        if (!isPatternCoveredByAny(candidate, this.readOnlyExceptionSubpaths)) {
          return SyscallResult<VfsSubpathAcl>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'SUBPATH_ATTENUATION_VIOLATION',
              message:
                  'Requested child readOnlyExceptionSubpath "$raw" ($candidate) widens parent readOnlyExceptionSubpaths (${this.readOnlyExceptionSubpaths.join(', ')}).',
              recoverable: false,
              details: <String, dynamic>{
                'requestedExceptionSubpath': candidate,
                'parentReadOnlyExceptionSubpaths':
                    this.readOnlyExceptionSubpaths,
              },
            ),
          );
        }
        if (!narrowed.contains(candidate)) {
          narrowed.add(candidate);
        }
      }
      childReadOnlyExceptions = List<String>.unmodifiable(narrowed);
    }

    if (!isWorkspaceMounted) {
      if (allowedSubpaths == null || allowedSubpaths.isEmpty) {
        return SyscallResult<VfsSubpathAcl>.success(
          VfsSubpathAcl(
            allowedWorkspaceSubpaths: null,
            deniedSubpaths: mergedDenied,
            readOnlySubpaths: mergedReadOnly,
            readOnlyExceptionSubpaths: childReadOnlyExceptions,
            caseInsensitive: caseInsensitive,
          ),
        );
      }
      return const SyscallResult<VfsSubpathAcl>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'SUBPATH_ATTENUATION_VIOLATION',
          message:
              'Cannot grant workspace subpaths from an unmounted parent VfsNamespace.',
          recoverable: false,
        ),
      );
    }

    if (allowedSubpaths == null) {
      return SyscallResult<VfsSubpathAcl>.success(
        VfsSubpathAcl(
          allowedWorkspaceSubpaths: allowedWorkspaceSubpaths,
          deniedSubpaths: mergedDenied,
          readOnlySubpaths: mergedReadOnly,
          readOnlyExceptionSubpaths: childReadOnlyExceptions,
          caseInsensitive: caseInsensitive,
        ),
      );
    }

    final rawList = allowedSubpaths.toList(growable: false);
    if (rawList.isEmpty) {
      return const SyscallResult<VfsSubpathAcl>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_ALLOWED_SUBPATHS',
          message: 'allowedSubpaths must be null or a non-empty list of paths.',
          recoverable: true,
        ),
      );
    }

    final normalized = <String>[];
    for (final raw in rawList) {
      final normResult = normalizeVirtualSubpath(raw);
      if (!normResult.ok) {
        return SyscallResult<VfsSubpathAcl>.failure(normResult.error!);
      }
      final candidate = normResult.value!;
      if (allowedWorkspaceSubpaths != null &&
          !isPathWithinSubpaths(candidate, allowedWorkspaceSubpaths!)) {
        return SyscallResult<VfsSubpathAcl>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'SUBPATH_ATTENUATION_VIOLATION',
            message:
                'Requested child subpath "$raw" ($candidate) exceeds parent allowed subpaths (${allowedWorkspaceSubpaths!.join(', ')}).',
            recoverable: false,
            details: <String, dynamic>{
              'requestedSubpath': candidate,
              'parentAllowedSubpaths': allowedWorkspaceSubpaths,
            },
          ),
        );
      }
      if (!normalized.contains(candidate)) {
        normalized.add(candidate);
      }
    }

    return SyscallResult<VfsSubpathAcl>.success(
      VfsSubpathAcl(
        allowedWorkspaceSubpaths: List<String>.unmodifiable(normalized),
        deniedSubpaths: mergedDenied,
        readOnlySubpaths: mergedReadOnly,
        readOnlyExceptionSubpaths: childReadOnlyExceptions,
        caseInsensitive: caseInsensitive,
      ),
    );
  }

  /// Returns true if [virtualPath] is equal to or nested beneath any entry in [subpaths].
  bool isPathWithinSubpaths(String virtualPath, List<String> subpaths) {
    final candidate = caseInsensitive ? virtualPath.toLowerCase() : virtualPath;
    for (final allowed in subpaths) {
      final normAllowed = caseInsensitive ? allowed.toLowerCase() : allowed;
      if (normAllowed == VfsPathNormalizer.virtualRoot) {
        return true;
      }
      if (candidate == normAllowed || candidate.startsWith('$normAllowed/')) {
        return true;
      }
    }
    return false;
  }

  /// Returns true if [virtualPath] matches [pattern] (supporting single-segment `*` wildcards).
  bool matchesSubpathPattern(String virtualPath, String pattern) {
    final vSegs = VfsPathNormalizer.extractVirtualSegments(virtualPath);
    final pSegs = VfsPathNormalizer.extractVirtualSegments(pattern);
    if (pSegs.isEmpty) {
      return true;
    }
    if (vSegs.length < pSegs.length) {
      return false;
    }
    for (var i = 0; i < pSegs.length; i++) {
      final pSeg = pSegs[i];
      final vSeg = vSegs[i];
      if (pSeg == '*') {
        if (vSeg.isEmpty || vSeg == '.' || vSeg == '..') {
          return false;
        }
        continue;
      }
      final match = caseInsensitive
          ? vSeg.toLowerCase() == pSeg.toLowerCase()
          : vSeg == pSeg;
      if (!match) {
        return false;
      }
    }
    return true;
  }

  /// Returns true if [virtualPath] matches any pattern in [patterns].
  bool isPathWithinPatterns(String virtualPath, List<String> patterns) {
    if (patterns.isEmpty) {
      return false;
    }
    for (final pattern in patterns) {
      if (matchesSubpathPattern(virtualPath, pattern)) {
        return true;
      }
    }
    return false;
  }

  /// Returns true if [childPattern] is covered (attenuated subset) by at least one pattern in [parentPatterns].
  bool isPatternCoveredByAny(String childPattern, List<String> parentPatterns) {
    final cSegs = VfsPathNormalizer.extractVirtualSegments(childPattern);
    for (final parent in parentPatterns) {
      final pSegs = VfsPathNormalizer.extractVirtualSegments(parent);
      if (cSegs.length < pSegs.length) {
        continue;
      }
      var covered = true;
      for (var i = 0; i < pSegs.length; i++) {
        final pSeg = pSegs[i];
        final cSeg = cSegs[i];
        if (pSeg == '*') {
          if (cSeg.isEmpty || cSeg == '.' || cSeg == '..') {
            covered = false;
            break;
          }
          continue;
        }
        if (cSeg == '*') {
          covered = false;
          break;
        }
        final match = caseInsensitive
            ? cSeg.toLowerCase() == pSeg.toLowerCase()
            : cSeg == pSeg;
        if (!match) {
          covered = false;
          break;
        }
      }
      if (covered) {
        return true;
      }
    }
    return false;
  }

  static List<String>? normalizeSubpathListOrThrow(
    Iterable<String>? rawList,
    String paramName,
  ) {
    if (rawList == null) {
      return null;
    }
    final normalized = <String>[];
    for (final raw in rawList) {
      final res = normalizeVirtualSubpath(raw);
      if (!res.ok) {
        throw ArgumentError.value(raw, paramName, res.error!.message);
      }
      if (!normalized.contains(res.value!)) {
        normalized.add(res.value!);
      }
    }
    return List<String>.unmodifiable(normalized);
  }

  static List<String>? normalizeSubpathPatternListOrThrow(
    Iterable<String>? rawList,
    String paramName,
  ) {
    if (rawList == null) {
      return null;
    }
    final normalized = <String>[];
    for (final raw in rawList) {
      final res = normalizeVirtualSubpathPattern(raw);
      if (!res.ok) {
        throw ArgumentError.value(raw, paramName, res.error!.message);
      }
      if (!normalized.contains(res.value!)) {
        normalized.add(res.value!);
      }
    }
    return List<String>.unmodifiable(normalized);
  }

  static SyscallError _subpathAttenuationError(String message) => SyscallError(
    code: SyscallErrorCode.eperm,
    reason: 'SUBPATH_ATTENUATION_VIOLATION',
    message: message,
    recoverable: false,
  );

  static SyscallResult<String> normalizeVirtualSubpathPattern(String raw) {
    final norm = VfsPathNormalizer.normalizeVirtualPath(
      raw,
      mountRoot: VfsPathNormalizer.virtualRoot,
      forbidDotDot: true,
      rejectPartialWildcard: true,
    );
    if (!norm.ok) {
      return SyscallResult<String>.failure(
        _subpathAttenuationError(switch (norm.failureKind!) {
          VirtualPathFailureKind.nulByte =>
            'Subpath pattern contains NUL byte.',
          VirtualPathFailureKind.empty => 'Subpath pattern must not be empty.',
          VirtualPathFailureKind.hostOrUnc =>
            'Subpath pattern "$raw" must be a virtual path under /workspace.',
          VirtualPathFailureKind.outsideMount =>
            'Subpath pattern "$raw" is outside /workspace.',
          VirtualPathFailureKind.escapesMount ||
          VirtualPathFailureKind.dotDotForbidden =>
            'Subpath pattern "$raw" must not contain ".." segments.',
          VirtualPathFailureKind.invalidWildcard =>
            'Subpath pattern "$raw" only supports single-segment "*" wildcards.',
        }),
      );
    }

    final stack = norm.segments!;
    if (stack.isEmpty) {
      return SyscallResult<String>.failure(
        _subpathAttenuationError(
          'Subpath pattern "$raw" must target a specific subpath inside /workspace.',
        ),
      );
    }

    if (VfsPathNormalizer.hasProtectedSegment(stack)) {
      return SyscallResult<String>.failure(
        _subpathAttenuationError(
          'Subpath pattern "$raw" targets a protected internal path.',
        ),
      );
    }

    return SyscallResult<String>.success(norm.virtualPath!);
  }

  static SyscallResult<String> normalizeVirtualSubpath(String raw) {
    final norm = VfsPathNormalizer.normalizeVirtualPath(
      raw,
      mountRoot: VfsPathNormalizer.virtualRoot,
    );
    if (!norm.ok) {
      return SyscallResult<String>.failure(
        _subpathAttenuationError(switch (norm.failureKind!) {
          VirtualPathFailureKind.nulByte =>
            'Allowed subpath contains NUL byte.',
          VirtualPathFailureKind.empty => 'Allowed subpath must not be empty.',
          VirtualPathFailureKind.hostOrUnc =>
            'Allowed subpath "$raw" must be a virtual path under /workspace.',
          VirtualPathFailureKind.outsideMount =>
            'Allowed subpath "$raw" is outside /workspace.',
          VirtualPathFailureKind.escapesMount ||
          VirtualPathFailureKind.dotDotForbidden =>
            'Allowed subpath "$raw" attempts to escape /workspace.',
          VirtualPathFailureKind.invalidWildcard =>
            'Allowed subpath "$raw" is invalid.',
        }),
      );
    }

    if (VfsPathNormalizer.hasProtectedSegment(norm.segments!)) {
      return SyscallResult<String>.failure(
        _subpathAttenuationError(
          'Allowed subpath "$raw" targets a protected internal path.',
        ),
      );
    }

    return SyscallResult<String>.success(norm.virtualPath!);
  }

  static SyscallResult<List<String>> _mergeAdditionalSubpaths(
    List<String> existing,
    Iterable<String>? additional,
  ) {
    if (additional == null) {
      return SyscallResult<List<String>>.success(existing);
    }
    final merged = List<String>.from(existing);
    for (final raw in additional) {
      final normResult = normalizeVirtualSubpath(raw);
      if (!normResult.ok) {
        return SyscallResult<List<String>>.failure(normResult.error!);
      }
      final candidate = normResult.value!;
      if (!merged.contains(candidate)) {
        merged.add(candidate);
      }
    }
    return SyscallResult<List<String>>.success(
      List<String>.unmodifiable(merged),
    );
  }
}
