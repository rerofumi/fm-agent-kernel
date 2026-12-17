import 'dart:io';

import 'package:path/path.dart' as p;

import 'skill_registry.dart';
import 'syscall_error.dart';
import 'vfs/vfs_path_normalizer.dart';
import 'vfs/vfs_subpath_acl.dart';

export 'vfs/vfs_path_normalizer.dart' show VfsPathResolution;

/// Private virtual filesystem namespace isolating agent I/O to `/workspace` and read-only `/skills` ([D-011], [D-003], [D-213], [D-219], [D-804], [D-904], [D-1310], [D-1905]).
///
/// Sole `dart:io` boundary within `packages/agent_kernel/lib/` (`E3-1`), delegating pure
/// virtual path normalization and subpath ACL logic to [VfsPathNormalizer] and [VfsSubpathAcl].
class VfsNamespace {
  factory VfsNamespace({
    required String workspaceHostRoot,
    Iterable<String>? allowedWorkspaceSubpaths,
    Iterable<String> deniedSubpaths = const <String>[],
    Iterable<String> readOnlySubpaths = const <String>[],
    Iterable<String> readOnlyExceptionSubpaths = const <String>[],
    SkillRegistry? skillsMount,
  }) {
    final acl = VfsSubpathAcl.fromRaw(
      allowedWorkspaceSubpaths: allowedWorkspaceSubpaths,
      deniedSubpaths: deniedSubpaths,
      readOnlySubpaths: readOnlySubpaths,
      readOnlyExceptionSubpaths: readOnlyExceptionSubpaths,
      caseInsensitive: Platform.isWindows,
    );
    return VfsNamespace._internal(
      workspaceHostRoot: _canonicalizeRoot(workspaceHostRoot),
      acl: acl,
      skillsMount: skillsMount,
    );
  }

  /// Creates an isolated sterile namespace with neither `/workspace` nor `/skills` mounted ([D-211], [D-213], [D-218]).
  const VfsNamespace.empty()
    : workspaceHostRoot = null,
      allowedWorkspaceSubpaths = null,
      deniedSubpaths = const <String>[],
      readOnlySubpaths = const <String>[],
      readOnlyExceptionSubpaths = const <String>[],
      _acl = null,
      skillsMount = null;

  VfsNamespace._internal({
    required this.workspaceHostRoot,
    required VfsSubpathAcl acl,
    required this.skillsMount,
  }) : allowedWorkspaceSubpaths = acl.allowedWorkspaceSubpaths,
       deniedSubpaths = acl.deniedSubpaths,
       readOnlySubpaths = acl.readOnlySubpaths,
       readOnlyExceptionSubpaths = acl.readOnlyExceptionSubpaths,
       _acl = acl;

  static const String virtualRoot = VfsPathNormalizer.virtualRoot;
  static const String skillsVirtualRoot = VfsPathNormalizer.skillsVirtualRoot;

  /// Canonical host directory mapped to `/workspace`, or `null` when unmounted (e.g., `WebResearcher`).
  final String? workspaceHostRoot;

  /// Optional list of normalized `/workspace/...` prefixes permitted in this namespace ([D-213]).
  ///
  /// When `null`, the entire mounted `/workspace` (minus protected internal and denied paths) is accessible.
  final List<String>? allowedWorkspaceSubpaths;

  /// Normalized `/workspace/...` subpaths completely invisible and denied for both read and write ([D-804]).
  final List<String> deniedSubpaths;

  /// Normalized `/workspace/...` subpaths permitted for reads but denied for writes ([D-804]).
  final List<String> readOnlySubpaths;

  /// Normalized `/workspace/...` subpath patterns (supporting single-segment `*`)
  /// exempted from [readOnlySubpaths] write restrictions, e.g. `/workspace/board/cards/*/artifacts` ([D-904]).
  final List<String> readOnlyExceptionSubpaths;

  final VfsSubpathAcl? _acl;

  VfsSubpathAcl get _effectiveAcl =>
      _acl ?? VfsSubpathAcl.empty(caseInsensitive: Platform.isWindows);

  /// Optional read-only `/skills` mount backed by a [SkillRegistry] ([D-219]).
  ///
  /// Always `null` in sterile namespaces such as `WebResearcher` (`VfsNamespace.empty()`).
  final SkillRegistry? skillsMount;

  /// Whether `/workspace` is mounted in this namespace.
  bool get isWorkspaceMounted => workspaceHostRoot != null;

  /// Whether `/skills` is mounted in this namespace ([D-219]).
  bool get isSkillsMounted => skillsMount != null;

  /// Returns a copy of this namespace with [skillsMount] replaced while preserving all ACLs ([D-804], [D-904]).
  VfsNamespace withSkillsMount(SkillRegistry? skills) {
    return VfsNamespace._internal(
      workspaceHostRoot: workspaceHostRoot,
      acl: _effectiveAcl,
      skillsMount: skills,
    );
  }

  /// Returns a copy of this namespace bound to [workspaceHostRoot] while preserving all ACLs ([D-804], [D-904]).
  VfsNamespace withWorkspaceHostRoot(
    String workspaceHostRoot, {
    SkillRegistry? skillsMount,
  }) {
    return VfsNamespace._internal(
      workspaceHostRoot: _canonicalizeRoot(workspaceHostRoot),
      acl: _effectiveAcl,
      skillsMount: skillsMount ?? this.skillsMount,
    );
  }

  static String _canonicalizeRoot(String root) {
    final dir = Directory(root);
    if (dir.existsSync()) {
      return p.normalize(
        VfsPathNormalizer.stripWindowsExtendedLengthPrefix(
          dir.resolveSymbolicLinksSync(),
        ),
      );
    }
    return p.normalize(
      p.absolute(VfsPathNormalizer.stripWindowsExtendedLengthPrefix(root)),
    );
  }

  /// Returns true if [segment] matches a protected internal directory or `.env` file.
  static bool isProtectedSegment(String segment) =>
      VfsPathNormalizer.isProtectedSegment(segment);

  /// Returns true if any segment of [relativeSegments] is protected.
  static bool hasProtectedSegment(Iterable<String> relativeSegments) =>
      VfsPathNormalizer.hasProtectedSegment(relativeSegments);

  /// Returns true if a normalized [virtualPath] targets a protected internal path.
  bool isProtectedVirtualPath(String virtualPath) =>
      VfsPathNormalizer.isProtectedVirtualPath(virtualPath);

  /// Returns true if a normalized [virtualPath] lies within [deniedSubpaths] ([D-804]).
  bool isDeniedVirtualPath(String virtualPath) =>
      _effectiveAcl.isDeniedVirtualPath(virtualPath);

  /// Returns true if a normalized [virtualPath] lies within [readOnlySubpaths]
  /// and is not exempted by [readOnlyExceptionSubpaths] ([D-804], [D-904]).
  bool isReadOnlyVirtualPath(String virtualPath) =>
      _effectiveAcl.isReadOnlyVirtualPath(virtualPath);

  /// Returns true if a directory entry at [virtualPath] must be auto-skipped during parent scans (`sys_glob` / `sys_grep`).
  ///
  /// Skips protected internal paths and [deniedSubpaths], but NEVER skips [readOnlySubpaths] ([D-804]).
  bool shouldSkipEntry(String virtualPath) =>
      isProtectedVirtualPath(virtualPath) || isDeniedVirtualPath(virtualPath);

  /// Returns true if a `glob` or `grep` pattern directly targets [deniedSubpaths] ([D-804]).
  bool isDeniedPattern(
    String rawPattern, {
    String baseVirtualPath = virtualRoot,
  }) =>
      _effectiveAcl.isDeniedPattern(
        rawPattern,
        baseVirtualPath: baseVirtualPath,
      );

  /// Returns true if a `glob` or `grep` pattern directly targets protected paths (`.jj`, `.git`, `.agent_os`, `.env*`).
  bool isProtectedPattern(String rawPattern) =>
      VfsPathNormalizer.patternReferencesProtectedPath(rawPattern);

  /// Converts a host path inside [workspaceHostRoot] into a normalized `/workspace/...` virtual path.
  String toVirtualPath(String hostPath) {
    final root = workspaceHostRoot;
    if (root == null) {
      throw StateError('Workspace is not mounted in this VfsNamespace.');
    }
    final normalizedHost = p.normalize(p.absolute(hostPath));
    final rel = p.relative(normalizedHost, from: root);
    if (rel == '.' || rel.isEmpty) {
      return virtualRoot;
    }
    final posixRel = rel.replaceAll('\\', '/');
    return '$virtualRoot/$posixRel';
  }

  /// Derives a child [VfsNamespace] enforcing monotonic subpath attenuation and ACL inheritance ([D-213], [D-804], [D-904]).
  SyscallResult<VfsNamespace> deriveForChild({
    Iterable<String>? allowedSubpaths,
    Iterable<String>? additionalDeniedSubpaths,
    Iterable<String>? additionalReadOnlySubpaths,
    Iterable<String>? readOnlyExceptionSubpaths,
    bool inheritSkillsMount = true,
  }) {
    final childSkills = inheritSkillsMount ? skillsMount : null;
    final root = workspaceHostRoot;

    final derivedAclResult = _effectiveAcl.deriveForChild(
      isWorkspaceMounted: root != null,
      allowedSubpaths: allowedSubpaths,
      additionalDeniedSubpaths: additionalDeniedSubpaths,
      additionalReadOnlySubpaths: additionalReadOnlySubpaths,
      readOnlyExceptionSubpaths: readOnlyExceptionSubpaths,
    );
    if (!derivedAclResult.ok) {
      return SyscallResult<VfsNamespace>.failure(derivedAclResult.error!);
    }

    final childAcl = derivedAclResult.value!;
    if (root == null &&
        childSkills == null &&
        childAcl.deniedSubpaths.isEmpty &&
        childAcl.readOnlySubpaths.isEmpty &&
        childAcl.readOnlyExceptionSubpaths.isEmpty) {
      return const SyscallResult<VfsNamespace>.success(VfsNamespace.empty());
    }

    return SyscallResult<VfsNamespace>.success(
      VfsNamespace._internal(
        workspaceHostRoot: root,
        acl: childAcl,
        skillsMount: childSkills,
      ),
    );
  }

  /// Convenience wrapper resolving a path for write operations (always denies read-only mounts such as `/skills`).
  SyscallResult<VfsPathResolution> resolveWriteVirtualPath(
    String rawPath, {
    bool allowRoot = false,
    bool checkProtected = true,
    bool checkSymlinks = true,
  }) {
    return resolveVirtualPath(
      rawPath,
      allowRoot: allowRoot,
      checkProtected: checkProtected,
      checkSymlinks: checkSymlinks,
      forWrite: true,
    );
  }

  /// Resolves and validates an agent-supplied virtual or workspace-relative path ([D-011], [D-213], [D-219], [D-1310]).
  SyscallResult<VfsPathResolution> resolveVirtualPath(
    String rawPath, {
    bool allowRoot = true,
    bool checkProtected = true,
    bool checkSymlinks = true,
    bool forWrite = false,
  }) {
    if (rawPath.contains('\x00')) {
      return const SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'OUT_OF_WORKSPACE_SCOPE',
          message: 'Path contains NUL byte and is rejected.',
          recoverable: true,
        ),
      );
    }

    final trimmed = rawPath.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PATH',
          message: 'Path must not be empty.',
          recoverable: true,
        ),
      );
    }

    // Reject UNC paths (`\\server\share` or `//server/share`) and Windows drive letters (`C:\...`).
    if (VfsPathNormalizer.isHostOrUncPath(trimmed)) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'OUT_OF_WORKSPACE_SCOPE',
          message:
              'Absolute host or UNC path "$rawPath" is outside /workspace.',
          recoverable: true,
          hint:
              'Use a virtual path under /workspace (e.g., /workspace/lib/main.dart).',
        ),
      );
    }

    final forward = trimmed.replaceAll('\\', '/');
    if (forward == skillsVirtualRoot ||
        forward.startsWith('$skillsVirtualRoot/')) {
      return _resolveSkillsPath(
        rawPath: rawPath,
        allowRoot: allowRoot,
        checkProtected: checkProtected,
        checkSymlinks: checkSymlinks,
        forWrite: forWrite,
      );
    }

    final hostRoot = workspaceHostRoot;
    if (hostRoot == null) {
      return const SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'WORKSPACE_NOT_MOUNTED',
          message:
              'Workspace is not mounted in this isolated namespace; /workspace paths cannot be accessed.',
          recoverable: false,
        ),
      );
    }

    final norm = VfsPathNormalizer.normalizeVirtualPath(
      rawPath,
      mountRoot: virtualRoot,
    );
    if (!norm.ok) {
      return switch (norm.failureKind!) {
        VirtualPathFailureKind.outsideMount =>
          SyscallResult<VfsPathResolution>.failure(
            SyscallError(
              code: SyscallErrorCode.eacces,
              reason: 'OUT_OF_WORKSPACE_SCOPE',
              message: 'Path "$rawPath" is outside /workspace.',
              recoverable: true,
              hint: 'Use a virtual path under /workspace.',
            ),
          ),
        VirtualPathFailureKind.escapesMount =>
          SyscallResult<VfsPathResolution>.failure(
            SyscallError(
              code: SyscallErrorCode.eacces,
              reason: 'OUT_OF_WORKSPACE_SCOPE',
              message: 'Path "$rawPath" attempts to escape /workspace.',
              recoverable: true,
              hint: 'Paths must remain within /workspace.',
            ),
          ),
        _ => SyscallResult<VfsPathResolution>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'OUT_OF_WORKSPACE_SCOPE',
            message: 'Path "$rawPath" is outside /workspace.',
            recoverable: true,
          ),
        ),
      };
    }

    final stack = norm.segments!;
    final virtualPath = norm.virtualPath!;

    if (stack.isEmpty && !allowRoot) {
      return const SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'ROOT_NOT_ALLOWED',
          message:
              'Operation requires a file or subdirectory path inside /workspace.',
          recoverable: true,
        ),
      );
    }

    if (checkProtected && hasProtectedSegment(stack)) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'PROTECTED_INTERNAL_PATH',
          message: 'Access to protected internal path "$rawPath" is denied.',
          recoverable: true,
          hint:
              'Internal VCS (.jj, .git), kernel (.agent_os), and secret (.env*) paths are protected.',
        ),
      );
    }

    final aclCheck = _effectiveAcl.evaluateWorkspaceAccess(
      rawPath: rawPath,
      virtualPath: virtualPath,
      forWrite: forWrite,
      isResolvedTarget: false,
    );
    if (aclCheck.error != null) {
      return SyscallResult<VfsPathResolution>.failure(aclCheck.error!);
    }

    final hostPath = stack.isEmpty
        ? hostRoot
        : p.normalize(p.joinAll(<String>[hostRoot, ...stack]));

    var resolvedIsReadOnly = aclCheck.isReadOnly;
    if (checkSymlinks) {
      final symlinkCheck = _verifyRealPathBoundary(
        hostRoot: hostRoot,
        hostPath: hostPath,
        rawPath: rawPath,
        checkProtected: checkProtected,
        forWrite: forWrite,
      );
      if (symlinkCheck.error != null) {
        return SyscallResult<VfsPathResolution>.failure(symlinkCheck.error!);
      }
      if (symlinkCheck.resolvedIsReadOnly) {
        resolvedIsReadOnly = true;
      }
    }

    return SyscallResult<VfsPathResolution>.success(
      VfsPathResolution(
        virtualPath: virtualPath,
        hostPath: hostPath,
        relativeSegments: List<String>.unmodifiable(stack),
        isRoot: stack.isEmpty,
        isReadOnly: resolvedIsReadOnly,
      ),
    );
  }

  SyscallResult<VfsPathResolution> _resolveSkillsPath({
    required String rawPath,
    required bool allowRoot,
    required bool checkProtected,
    required bool checkSymlinks,
    required bool forWrite,
  }) {
    if (forWrite) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'READ_ONLY_SKILL_MOUNT',
          message:
              'Mount /skills is read-only; write operations to "$rawPath" are denied.',
          recoverable: true,
          hint: 'Use /workspace for writable files; /skills is read-only.',
        ),
      );
    }

    final registry = skillsMount;
    if (registry == null) {
      return const SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SKILLS_NOT_MOUNTED',
          message:
              '/skills is not mounted in this isolated namespace; skill paths cannot be accessed.',
          recoverable: false,
        ),
      );
    }

    final norm = VfsPathNormalizer.normalizeVirtualPath(
      rawPath,
      mountRoot: skillsVirtualRoot,
    );
    if (!norm.ok) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'OUT_OF_SKILLS_SCOPE',
          message: 'Path "$rawPath" attempts to escape /skills.',
          recoverable: true,
          hint: 'Paths must remain within /skills/<skillName>.',
        ),
      );
    }

    final stack = norm.segments!;
    if (stack.isEmpty) {
      if (!allowRoot) {
        return const SyscallResult<VfsPathResolution>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'ROOT_NOT_ALLOWED',
            message: 'Operation requires a skill file path inside /skills.',
            recoverable: true,
          ),
        );
      }
      return const SyscallResult<VfsPathResolution>.success(
        VfsPathResolution(
          virtualPath: skillsVirtualRoot,
          hostPath: '',
          relativeSegments: <String>[],
          isRoot: true,
          isReadOnly: true,
          isSkillsMount: true,
        ),
      );
    }

    final requestedSkill = stack.first;
    final manifest = registry.lookup(requestedSkill);
    if (manifest == null) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'SKILL_NOT_FOUND',
          message: 'Skill "$requestedSkill" is not mounted under /skills.',
          recoverable: true,
          hint: 'Call sys_skill_list to inspect mounted skills.',
        ),
      );
    }

    final subSegments = stack.sublist(1);
    if (checkProtected && hasProtectedSegment(subSegments)) {
      return SyscallResult<VfsPathResolution>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'PROTECTED_INTERNAL_PATH',
          message: 'Access to protected internal path "$rawPath" is denied.',
          recoverable: true,
        ),
      );
    }

    final hostSkillRoot = _canonicalizeRoot(manifest.hostDirectoryPath);
    final hostPath = subSegments.isEmpty
        ? hostSkillRoot
        : p.normalize(p.joinAll(<String>[hostSkillRoot, ...subSegments]));

    if (checkSymlinks) {
      final symlinkCheck = _verifyRealPathBoundary(
        hostRoot: hostSkillRoot,
        hostPath: hostPath,
        rawPath: rawPath,
        checkProtected: checkProtected,
        checkSubpaths: false,
        forWrite: forWrite,
        outOfScopeReason: 'OUT_OF_SKILLS_SCOPE',
        scopeLabel: '$skillsVirtualRoot/${manifest.name}',
      );
      if (symlinkCheck.error != null) {
        return SyscallResult<VfsPathResolution>.failure(symlinkCheck.error!);
      }
    }

    final normalizedVirtualPath = subSegments.isEmpty
        ? '$skillsVirtualRoot/${manifest.name}'
        : '$skillsVirtualRoot/${manifest.name}/${subSegments.join('/')}';

    return SyscallResult<VfsPathResolution>.success(
      VfsPathResolution(
        virtualPath: normalizedVirtualPath,
        hostPath: hostPath,
        relativeSegments: List<String>.unmodifiable(stack),
        isRoot: false,
        isReadOnly: true,
        isSkillsMount: true,
        skillName: manifest.name,
      ),
    );
  }

  ({SyscallError? error, bool resolvedIsReadOnly}) _verifyRealPathBoundary({
    required String hostRoot,
    required String hostPath,
    required String rawPath,
    required bool checkProtected,
    bool checkSubpaths = true,
    bool forWrite = false,
    String outOfScopeReason = 'OUT_OF_WORKSPACE_SCOPE',
    String scopeLabel = '/workspace',
  }) {
    // Walk up until the deepest existing entity (following non-link ancestors, catching links).
    var probe = hostPath;
    while (true) {
      final entityType = FileSystemEntity.typeSync(probe, followLinks: false);
      if (entityType != FileSystemEntityType.notFound) {
        String resolved;
        try {
          if (entityType == FileSystemEntityType.link) {
            final linkTarget =
                VfsPathNormalizer.stripWindowsExtendedLengthPrefix(
                  Link(probe).targetSync(),
                );
            final candidate = p.isAbsolute(linkTarget)
                ? p.normalize(linkTarget)
                : p.normalize(p.join(p.dirname(probe), linkTarget));
            // If target itself exists, resolve it fully; otherwise validate candidate boundary.
            if (FileSystemEntity.typeSync(candidate, followLinks: true) !=
                FileSystemEntityType.notFound) {
              resolved = p.normalize(
                VfsPathNormalizer.stripWindowsExtendedLengthPrefix(
                  File(candidate).existsSync()
                      ? File(candidate).resolveSymbolicLinksSync()
                      : Directory(candidate).resolveSymbolicLinksSync(),
                ),
              );
            } else {
              resolved = candidate;
            }
          } else if (entityType == FileSystemEntityType.directory) {
            resolved = p.normalize(
              VfsPathNormalizer.stripWindowsExtendedLengthPrefix(
                Directory(probe).resolveSymbolicLinksSync(),
              ),
            );
          } else {
            resolved = p.normalize(
              VfsPathNormalizer.stripWindowsExtendedLengthPrefix(
                File(probe).resolveSymbolicLinksSync(),
              ),
            );
          }
        } on FileSystemException {
          return (
            error: SyscallError(
              code: SyscallErrorCode.eacces,
              reason: outOfScopeReason,
              message:
                  'Symbolic link or junction for "$rawPath" could not be verified within $scopeLabel.',
              recoverable: true,
            ),
            resolvedIsReadOnly: false,
          );
        }

        final effectiveResolvedHostPath = probe == hostPath
            ? resolved
            : p.normalize(p.join(resolved, p.relative(hostPath, from: probe)));

        if (!_isInsideRoot(resolved, hostRoot) ||
            !_isInsideRoot(effectiveResolvedHostPath, hostRoot)) {
          return (
            error: SyscallError(
              code: SyscallErrorCode.eacces,
              reason: outOfScopeReason,
              message:
                  'Resolved real path for "$rawPath" escapes $scopeLabel boundary.',
              recoverable: true,
            ),
            resolvedIsReadOnly: false,
          );
        }

        if (checkProtected) {
          final resolvedRel = p.relative(
            effectiveResolvedHostPath,
            from: hostRoot,
          );
          if (resolvedRel != '.' && resolvedRel.isNotEmpty) {
            final relSegs = resolvedRel
                .replaceAll('\\', '/')
                .split('/')
                .where((s) => s.isNotEmpty);
            if (hasProtectedSegment(relSegs)) {
              return (
                error: SyscallError(
                  code: SyscallErrorCode.eacces,
                  reason: 'PROTECTED_INTERNAL_PATH',
                  message:
                      'Resolved target of "$rawPath" points to a protected internal path.',
                  recoverable: true,
                ),
                resolvedIsReadOnly: false,
              );
            }
          }
        }

        var resolvedIsReadOnly = false;
        if (checkSubpaths) {
          final effectiveResolvedVirtual =
              toVirtualPath(effectiveResolvedHostPath);
          final aclCheck = _effectiveAcl.evaluateWorkspaceAccess(
            rawPath: rawPath,
            virtualPath: effectiveResolvedVirtual,
            forWrite: forWrite,
            isResolvedTarget: true,
          );
          if (aclCheck.error != null) {
            return (
              error: aclCheck.error,
              resolvedIsReadOnly: aclCheck.isReadOnly,
            );
          }
          resolvedIsReadOnly = aclCheck.isReadOnly;
        }
        return (error: null, resolvedIsReadOnly: resolvedIsReadOnly);
      }

      final parent = p.dirname(probe);
      if (parent == probe || !_isInsideRoot(parent, hostRoot)) {
        break;
      }
      probe = parent;
    }
    return (error: null, resolvedIsReadOnly: false);
  }

  static bool _isInsideRoot(String candidatePath, String normRoot) {
    final normCandidate = p.normalize(candidatePath);
    if (Platform.isWindows) {
      final cLower = normCandidate.toLowerCase();
      final rLower = normRoot.toLowerCase();
      if (cLower == rLower) {
        return true;
      }
      final sep = Platform.pathSeparator;
      final prefix = rLower.endsWith(sep) ? rLower : '$rLower$sep';
      return cLower.startsWith(prefix);
    } else {
      if (normCandidate == normRoot) {
        return true;
      }
      final prefix = normRoot.endsWith('/') ? normRoot : '$normRoot/';
      return normCandidate.startsWith(prefix);
    }
  }
}
