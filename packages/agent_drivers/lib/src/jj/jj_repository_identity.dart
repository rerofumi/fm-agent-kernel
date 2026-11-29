import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

/// Exception thrown by [JjRepositoryIdentityResolver.resolve] when `.jj/repo` resolution fails ([D-802]).
class JjRepositoryIdentityException implements Exception {
  const JjRepositoryIdentityException(this.error);

  final SyscallError error;

  @override
  String toString() =>
      'JjRepositoryIdentityException(${error.code.codeName}: ${error.reason} - ${error.message})';
}

/// Resolved canonical identity of a Jujutsu repository store backing a workspace ([D-802], [D-813]).
final class JjRepositoryIdentity {
  const JjRepositoryIdentity({
    required this.workspaceRoot,
    required this.storePath,
    required this.canonicalStoreKey,
    required this.isSecondaryWorkspace,
  });

  /// Canonicalized host path of the inspected workspace root.
  final String workspaceRoot;

  /// Canonicalized host path of the backing `.jj/repo` directory.
  final String storePath;

  /// Platform-normalized comparison and lock-registry key (lowercased on Windows).
  final String canonicalStoreKey;

  /// True when `<workspaceRoot>/.jj/repo` was a pointer file (secondary workspace).
  final bool isSecondaryWorkspace;

  /// Resolves [workspacePath] and returns a [SyscallResult] without throwing ([D-802]).
  static SyscallResult<JjRepositoryIdentity> tryResolve(String workspacePath) =>
      const JjRepositoryIdentityResolver().tryResolve(workspacePath);

  /// Resolves [workspacePath], throwing [JjRepositoryIdentityException] on failure.
  static JjRepositoryIdentity resolve(String workspacePath) =>
      const JjRepositoryIdentityResolver().resolve(workspacePath);

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is JjRepositoryIdentity &&
        other.canonicalStoreKey == canonicalStoreKey;
  }

  @override
  int get hashCode => canonicalStoreKey.hashCode;
}

/// Deterministic `.jj/repo` pointer resolver anchored at `<ws>/.jj` ([D-802], [D-813]).
class JjRepositoryIdentityResolver {
  const JjRepositoryIdentityResolver({
    this.maxPointerDepth = 4,
  });

  /// Maximum number of `.jj/repo` pointer hops permitted before rejecting as depth exceeded.
  final int maxPointerDepth;

  static const int _maxPointerBytes = 4096;

  /// Resolves [workspacePath] and throws [JjRepositoryIdentityException] on error.
  JjRepositoryIdentity resolve(String workspacePath) {
    final result = tryResolve(workspacePath);
    if (!result.ok) {
      throw JjRepositoryIdentityException(result.error!);
    }
    return result.value!;
  }

  /// Resolves [workspacePath] into a [JjRepositoryIdentity] using Fail-Closed checks ([D-802]).
  SyscallResult<JjRepositoryIdentity> tryResolve(String workspacePath) {
    if (workspacePath.contains('\x00') ||
        workspacePath.trim().isEmpty ||
        !p.isAbsolute(stripExtendedLengthPrefix(workspacePath.trim()))) {
      return SyscallResult<JjRepositoryIdentity>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'RELATIVE_PATH_NOT_ALLOWED',
          message:
              'Workspace path "$workspacePath" must be an absolute path without NUL bytes.',
          recoverable: true,
        ),
      );
    }

    final wsRoot = p.normalize(stripExtendedLengthPrefix(workspacePath.trim()));
    final wsDir = Directory(wsRoot);
    if (!wsDir.existsSync()) {
      return SyscallResult<JjRepositoryIdentity>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_JJ_REPO',
          message: 'Workspace directory "$wsRoot" does not exist.',
          recoverable: true,
        ),
      );
    }

    final jjDir = Directory(p.join(wsRoot, '.jj'));
    if (!jjDir.existsSync()) {
      return SyscallResult<JjRepositoryIdentity>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_JJ_REPO',
          message:
              'Directory "$wsRoot" is not a Jujutsu repository (missing .jj directory).',
          recoverable: true,
        ),
      );
    }

    final String canonicalWsRoot;
    try {
      canonicalWsRoot = p.normalize(
        stripExtendedLengthPrefix(wsDir.resolveSymbolicLinksSync()),
      );
    } on FileSystemException catch (e) {
      return SyscallResult<JjRepositoryIdentity>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'NOT_A_JJ_REPO',
          message: 'Failed to canonicalize workspace "$wsRoot": ${e.message}',
          recoverable: false,
        ),
      );
    }

    var currentEntry = p.normalize(p.join(wsRoot, '.jj', 'repo'));
    final visited = <String>{};
    var depth = 0;

    while (true) {
      final visitKey = _platformKey(currentEntry);
      if (!visited.add(visitKey)) {
        return SyscallResult<JjRepositoryIdentity>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_REPO_POINTER_CYCLE',
            message:
                'Detected cycle while following .jj/repo pointer at "$currentEntry".',
            recoverable: false,
          ),
        );
      }

      if (depth > maxPointerDepth) {
        return SyscallResult<JjRepositoryIdentity>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'JJ_REPO_POINTER_DEPTH_EXCEEDED',
            message:
                'Exceeded maximum .jj/repo pointer depth ($maxPointerDepth) at "$currentEntry".',
            recoverable: false,
          ),
        );
      }

      final entityType = FileSystemEntity.typeSync(
        currentEntry,
        followLinks: true,
      );

      if (entityType == FileSystemEntityType.notFound) {
        return SyscallResult<JjRepositoryIdentity>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'JJ_REPO_STORE_NOT_FOUND',
            message: 'Jujutsu repo store or pointer "$currentEntry" was not found.',
            recoverable: false,
          ),
        );
      }

      if (entityType == FileSystemEntityType.directory) {
        final storeDir = Directory(p.join(currentEntry, 'store'));
        if (!storeDir.existsSync()) {
          return SyscallResult<JjRepositoryIdentity>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_JJ_REPO_STORE',
              message:
                  'Resolved .jj/repo directory "$currentEntry" is missing a "store" subdirectory.',
              recoverable: false,
            ),
          );
        }

        final String realStorePath;
        try {
          realStorePath = p.normalize(
            stripExtendedLengthPrefix(
              Directory(currentEntry).resolveSymbolicLinksSync(),
            ),
          );
        } on FileSystemException catch (e) {
          return SyscallResult<JjRepositoryIdentity>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'INVALID_JJ_REPO_STORE',
              message:
                  'Failed to resolve real path for .jj/repo "$currentEntry": ${e.message}',
              recoverable: false,
            ),
          );
        }

        return SyscallResult<JjRepositoryIdentity>.success(
          JjRepositoryIdentity(
            workspaceRoot: canonicalWsRoot,
            storePath: realStorePath,
            canonicalStoreKey: _platformKey(realStorePath),
            isSecondaryWorkspace: depth > 0,
          ),
        );
      }

      if (entityType == FileSystemEntityType.file) {
        final List<int> bytes;
        try {
          bytes = File(currentEntry).readAsBytesSync();
        } on FileSystemException catch (e) {
          return SyscallResult<JjRepositoryIdentity>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'CORRUPTED_JJ_REPO_POINTER',
              message:
                  'Failed to read .jj/repo pointer file "$currentEntry": ${e.message}',
              recoverable: false,
            ),
          );
        }

        if (bytes.isEmpty ||
            bytes.length > _maxPointerBytes ||
            bytes.contains(0)) {
          return SyscallResult<JjRepositoryIdentity>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CORRUPTED_JJ_REPO_POINTER',
              message:
                  'Pointer file "$currentEntry" is empty, too large, or contains NUL bytes.',
              recoverable: false,
            ),
          );
        }

        final String rawText;
        try {
          rawText = utf8.decode(bytes, allowMalformed: false);
        } on FormatException {
          return SyscallResult<JjRepositoryIdentity>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CORRUPTED_JJ_REPO_POINTER',
              message:
                  'Pointer file "$currentEntry" does not contain valid UTF-8 text.',
              recoverable: false,
            ),
          );
        }

        final withoutTrailingNewlines =
            rawText.replaceFirst(RegExp(r'[\r\n]+$'), '');
        if (withoutTrailingNewlines.trim().isEmpty) {
          return SyscallResult<JjRepositoryIdentity>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'CORRUPTED_JJ_REPO_POINTER',
              message:
                  'Pointer file "$currentEntry" resolved to an empty target path.',
              recoverable: false,
            ),
          );
        }

        // Strip Windows extended-length prefix BEFORE p.isAbsolute / p.normalize ([D-802] §1.2).
        final stripped = stripExtendedLengthPrefix(withoutTrailingNewlines);
        final adapted = Platform.isWindows
            ? stripped.replaceAll('/', r'\')
            : stripped;

        final String nextEntry;
        if (p.isAbsolute(adapted)) {
          nextEntry = p.normalize(adapted);
        } else {
          // Relative pointers are anchored at `<ws>/.jj` (`p.dirname(currentEntry)`).
          nextEntry = p.normalize(p.join(p.dirname(currentEntry), adapted));
        }

        currentEntry = nextEntry;
        depth++;
        continue;
      }

      return SyscallResult<JjRepositoryIdentity>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'CORRUPTED_JJ_REPO_POINTER',
          message:
              'Unexpected filesystem entity type ($entityType) at "$currentEntry".',
          recoverable: false,
        ),
      );
    }
  }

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

  static String _platformKey(String normalizedPath) =>
      Platform.isWindows ? normalizedPath.toLowerCase() : normalizedPath;
}
