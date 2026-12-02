import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import '../common/host_path_utils.dart';

/// Metadata for a regular workspace file discovered during bounded directory traversal ([D-011], [D-1308]).
class CollectedWorkspaceFile {
  const CollectedWorkspaceFile({
    required this.virtualPath,
    required this.hostPath,
    required this.relFromWorkspaceRoot,
    required this.relFromBase,
  });

  final String virtualPath;
  final String hostPath;
  final String relFromWorkspaceRoot;
  final String relFromBase;
}

/// Glob pattern safety validation, compilation, and symlink-checked workspace traversal ([D-011], [D-804], [D-1308]).
final class FsGlobMatcher {
  const FsGlobMatcher._();

  static final RegExp _drivePrefixPattern = RegExp(r'^[a-zA-Z]:');

  /// Validates that [rawPattern] stays within `/workspace`, avoids protected internal
  /// directories (`.jj`, `.git`, `.agent_os`, `.env*`), and cannot escape denied persona paths.
  static SyscallError? validatePatternSafety(
    String rawPattern, {
    required VfsNamespace namespace,
    String baseVirtualPath = VfsNamespace.virtualRoot,
  }) {
    if (rawPattern.contains('\x00')) {
      return const SyscallError(
        code: SyscallErrorCode.eacces,
        reason: 'OUT_OF_WORKSPACE_SCOPE',
        message: 'Pattern contains NUL byte and is rejected.',
        recoverable: true,
      );
    }
    final trimmed = rawPattern.trim();
    if (trimmed.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_GLOB_PATTERN',
        message: 'Pattern must not be empty.',
        recoverable: true,
      );
    }
    if (trimmed.startsWith(r'\\') ||
        trimmed.startsWith('//') ||
        _drivePrefixPattern.hasMatch(trimmed)) {
      return SyscallError(
        code: SyscallErrorCode.eacces,
        reason: 'OUT_OF_WORKSPACE_SCOPE',
        message: 'Pattern "$rawPattern" targets outside /workspace.',
        recoverable: true,
      );
    }
    final forward = trimmed.replaceAll('\\', '/');
    if (forward.startsWith('/') &&
        forward != VfsNamespace.virtualRoot &&
        !forward.startsWith('${VfsNamespace.virtualRoot}/')) {
      return SyscallError(
        code: SyscallErrorCode.eacces,
        reason: 'OUT_OF_WORKSPACE_SCOPE',
        message: 'Pattern "$rawPattern" is outside /workspace.',
        recoverable: true,
      );
    }
    final rel = forward.startsWith('${VfsNamespace.virtualRoot}/')
        ? forward.substring(VfsNamespace.virtualRoot.length + 1)
        : (forward == VfsNamespace.virtualRoot ? '' : forward);
    var depth = 0;
    for (final seg in rel.split('/')) {
      if (seg.isEmpty || seg == '.') {
        continue;
      }
      if (seg == '..') {
        depth--;
        if (depth < 0) {
          return SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'OUT_OF_WORKSPACE_SCOPE',
            message: 'Pattern "$rawPattern" attempts to escape /workspace.',
            recoverable: true,
          );
        }
      } else {
        depth++;
      }
    }

    if (namespace.isProtectedPattern(rawPattern)) {
      return SyscallError(
        code: SyscallErrorCode.eacces,
        reason: 'PROTECTED_INTERNAL_PATH',
        message:
            'Pattern "$rawPattern" directly targets a protected internal path (.jj, .git, .agent_os, .env*).',
        recoverable: true,
      );
    }

    if (namespace.isDeniedPattern(rawPattern, baseVirtualPath: baseVirtualPath)) {
      return SyscallError(
        code: SyscallErrorCode.eacces,
        reason: 'PROTECTED_PERSONA_PATH',
        message: 'Pattern "$rawPattern" directly targets a protected persona path.',
        recoverable: true,
      );
    }

    // Resolve deterministic non-wildcard prefix through symlinks/junctions to prevent bypass ([D-804]).
    if (namespace.deniedSubpaths.isNotEmpty) {
      final wildcardIdx = forward.indexOf(RegExp(r'[*?\[\{]'));
      String deterministicPrefix;
      if (wildcardIdx == -1) {
        deterministicPrefix = forward;
      } else if (wildcardIdx == 0) {
        deterministicPrefix = '';
      } else if (forward[wildcardIdx - 1] == '/') {
        deterministicPrefix = forward.substring(0, wildcardIdx - 1);
      } else {
        final lastSlash = forward.lastIndexOf('/', wildcardIdx - 1);
        deterministicPrefix =
            lastSlash == -1 ? '' : forward.substring(0, lastSlash);
      }
      if (deterministicPrefix.isNotEmpty) {
        final normBase = baseVirtualPath.trim().replaceAll('\\', '/');
        final combined = deterministicPrefix == VfsNamespace.virtualRoot ||
                deterministicPrefix.startsWith('${VfsNamespace.virtualRoot}/')
            ? deterministicPrefix
            : (normBase == VfsNamespace.virtualRoot ||
                    normBase.startsWith('${VfsNamespace.virtualRoot}/'))
                ? '$normBase/$deterministicPrefix'
                : '${VfsNamespace.virtualRoot}/$normBase/$deterministicPrefix';
        final checkRes = namespace.resolveVirtualPath(
          combined,
          allowRoot: true,
          checkProtected: false,
          checkSymlinks: true,
        );
        if (!checkRes.ok &&
            checkRes.error!.reason == 'PROTECTED_PERSONA_PATH') {
          return checkRes.error;
        }
      }
    }
    return null;
  }

  /// Compiles a user-supplied glob pattern for `sys_glob`.
  static SyscallResult<({Glob matcher, bool matchFromWorkspaceRoot})>
      compileGlobPattern(String pattern) {
    final normalizedInput = pattern.trim().replaceAll('\\', '/');
    final bool matchFromWorkspaceRoot =
        normalizedInput == VfsNamespace.virtualRoot ||
            normalizedInput.startsWith('${VfsNamespace.virtualRoot}/');

    var effectivePattern = normalizedInput;
    if (matchFromWorkspaceRoot) {
      effectivePattern = normalizedInput == VfsNamespace.virtualRoot
          ? ''
          : normalizedInput.substring(VfsNamespace.virtualRoot.length + 1);
    } else if (effectivePattern.startsWith('./')) {
      effectivePattern = effectivePattern.substring(2);
    }

    if (effectivePattern.isEmpty) {
      return const SyscallResult<
          ({Glob matcher, bool matchFromWorkspaceRoot})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_GLOB_PATTERN',
          message: 'Glob pattern must not be empty.',
          recoverable: true,
        ),
      );
    }

    try {
      final matcher = Glob(
        effectivePattern,
        context: p.posix,
        caseSensitive: !Platform.isWindows,
      );
      return SyscallResult<
          ({Glob matcher, bool matchFromWorkspaceRoot})>.success(
        (matcher: matcher, matchFromWorkspaceRoot: matchFromWorkspaceRoot),
      );
    } on Object catch (e) {
      return SyscallResult<
          ({Glob matcher, bool matchFromWorkspaceRoot})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_GLOB_PATTERN',
          message: 'Invalid glob pattern "$pattern": $e',
          recoverable: true,
        ),
      );
    }
  }

  /// Compiles an optional `includeGlob` filter for `sys_grep`.
  static SyscallResult<({Glob matcher, bool basenameOnly})> compileIncludeGlob(
    String includeGlob,
  ) {
    var normInclude = includeGlob.trim().replaceAll('\\', '/');
    if (normInclude.startsWith('${VfsNamespace.virtualRoot}/')) {
      normInclude = normInclude.substring(VfsNamespace.virtualRoot.length + 1);
    } else if (normInclude.startsWith('./')) {
      normInclude = normInclude.substring(2);
    }
    final basenameOnly = !normInclude.contains('/');
    try {
      final matcher = Glob(
        normInclude,
        context: p.posix,
        caseSensitive: !Platform.isWindows,
      );
      return SyscallResult<({Glob matcher, bool basenameOnly})>.success(
        (matcher: matcher, basenameOnly: basenameOnly),
      );
    } on Object catch (e) {
      return SyscallResult<({Glob matcher, bool basenameOnly})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_GLOB_PATTERN',
          message: 'Invalid includeGlob "$includeGlob": $e',
          recoverable: true,
        ),
      );
    }
  }

  /// Traverses [baseRes] recursively while skipping protected entries and blocking symlink/junction escapes.
  static List<CollectedWorkspaceFile> collectWorkspaceFiles(
    VfsPathResolution baseRes, {
    required VfsNamespace namespace,
  }) {
    final results = <CollectedWorkspaceFile>[];
    final visitedCanonicalDirs = <String>{};
    final queue = <({String hostDir, String relFromBase})>[
      (hostDir: baseRes.hostPath, relFromBase: ''),
    ];

    try {
      final canonicalBase = HostPathUtils.resolveRealPath(baseRes.hostPath);
      visitedCanonicalDirs.add(HostPathUtils.platformKey(canonicalBase));
    } on FileSystemException {
      return results;
    }

    while (queue.isNotEmpty) {
      final current = queue.removeLast();
      final List<FileSystemEntity> entries;
      try {
        entries = Directory(current.hostDir).listSync(followLinks: false);
      } on FileSystemException {
        continue;
      }

      for (final entity in entries) {
        final name = p.basename(entity.path);
        final relFromBase =
            current.relFromBase.isEmpty ? name : '${current.relFromBase}/$name';
        final virtualPath = namespace.toVirtualPath(entity.path);

        if (namespace.shouldSkipEntry(virtualPath)) {
          continue;
        }

        // Verify real-path boundary to block symlinks/junctions escaping /workspace or pointing into protected dirs.
        final verified = namespace.resolveVirtualPath(
          virtualPath,
          allowRoot: false,
          checkProtected: true,
          checkSymlinks: true,
        );
        if (!verified.ok) {
          continue;
        }

        final rawType = FileSystemEntity.typeSync(
          entity.path,
          followLinks: false,
        );
        FileSystemEntityType effectiveType = rawType;
        if (rawType == FileSystemEntityType.link) {
          effectiveType = FileSystemEntity.typeSync(
            entity.path,
            followLinks: true,
          );
        }

        if (effectiveType == FileSystemEntityType.directory) {
          try {
            final canonical = HostPathUtils.resolveRealPath(entity.path);
            final key = HostPathUtils.platformKey(canonical);
            if (visitedCanonicalDirs.add(key)) {
              queue.add((hostDir: entity.path, relFromBase: relFromBase));
            }
          } on FileSystemException {
            continue;
          }
        } else if (effectiveType == FileSystemEntityType.file) {
          final relFromRoot = verified.value!.relativeSegments.join('/');
          results.add(
            CollectedWorkspaceFile(
              virtualPath: verified.value!.virtualPath,
              hostPath: verified.value!.hostPath,
              relFromWorkspaceRoot: relFromRoot,
              relFromBase: relFromBase,
            ),
          );
        }
      }
    }

    return results;
  }
}
