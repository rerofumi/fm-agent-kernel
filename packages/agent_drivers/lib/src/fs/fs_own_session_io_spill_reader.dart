import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../audit/file_payload_spill_backend.dart';
import '../common/utf8_text_guard.dart';

/// Result payload returned by [FsOwnSessionIoSpillReader.readOwnSpillFile] ([D-002]).
final class FsOwnSessionIoSpillContent {
  const FsOwnSessionIoSpillContent({
    required this.virtualPath,
    required this.text,
    required this.bytes,
    required this.sha256Hex,
    required this.modifiedUtc,
  });

  final String virtualPath;
  final String text;
  final List<int> bytes;
  final String sha256Hex;
  final String modifiedUtc;
}

/// Strictly bounded HostFS reader for a caller session's own `io_spill` files
/// without loosening Ring 0 `VfsPathNormalizer.protectedSegments` (`.agent_os`) ([D-002]).
final class FsOwnSessionIoSpillReader {
  const FsOwnSessionIoSpillReader._();

  static final RegExp _spillPathPattern = RegExp(
    r'^/workspace/\.agent_os/io_spill/([^/]+)/([A-Za-z0-9._-]+\.txt)$',
  );

  static final String _deterministicInMemoryModifiedUtc =
      DateTime.fromMillisecondsSinceEpoch(0, isUtc: true).toIso8601String();

  /// Parses [rawPath] if and only if it is a strict single-file virtual path
  /// matching `/workspace/.agent_os/io_spill/<session>/<file>.txt` with no NUL
  /// byte or `.` / `..` segments.
  static ({String normalizedVirtualPath, String dirSession, String fileName})?
      tryParseSpillVirtualPath(String rawPath) {
    if (rawPath.contains('\x00')) {
      return null;
    }
    final normalized = rawPath.trim().replaceAll('\\', '/');
    for (final seg in normalized.split('/')) {
      if (seg == '..' || seg == '.') {
        return null;
      }
    }
    final match = _spillPathPattern.firstMatch(normalized);
    if (match == null) {
      return null;
    }
    return (
      normalizedVirtualPath: normalized,
      dirSession: match.group(1)!,
      fileName: match.group(2)!,
    );
  }

  /// Returns `true` when [rawPath] strictly matches a single-file `io_spill`
  /// virtual path and contains no NUL byte or relative path segments.
  static bool isStrictSpillVirtualPath(String rawPath) =>
      tryParseSpillVirtualPath(rawPath) != null;

  /// Reads an own-session `io_spill` file at [rawVirtualPath] for [callerSessionId].
  ///
  /// Enforces:
  /// 1. Mounted workspace namespace (`effectiveNamespace.isWorkspaceMounted`).
  /// 2. Strict virtual path match `/workspace/.agent_os/io_spill/<session>/<file>.txt`
  ///    with zero NUL bytes or `.` / `..` segments.
  /// 3. Exact match between `<session>` and `sanitizeSinglePathSegment(callerSessionId)`.
  /// 4. Backend-accurate resolution:
  ///    - `InMemoryPayloadSpillBackend`: reads from `spilledFiles[normalizedVirtualPath]`.
  ///    - `NoopPayloadSpillBackend`: Fail-Closed `ENOENT: IO_SPILL_NOT_AVAILABLE`.
  ///    - `FilePayloadSpillBackend` / host file backend: resolves root from
  ///      `spillBackend.workspaceHostRoot ?? ioCapper.workspaceHostRoot ?? spillStateRootDir`
  ///      (never `effectiveNamespace.workspaceHostRoot`), verifies all 4 levels are
  ///      non-symlink entities with expected directory/file types and `p.isWithin`,
  ///      and validates strict UTF-8 / non-NUL content via [Utf8TextGuard].
  static Future<SyscallResult<FsOwnSessionIoSpillContent>> readOwnSpillFile({
    required String rawVirtualPath,
    required VfsNamespace effectiveNamespace,
    required IoPayloadCapper ioCapper,
    String? spillStateRootDir,
    String? callerSessionId,
  }) async {
    if (!effectiveNamespace.isWorkspaceMounted) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'WORKSPACE_NOT_MOUNTED',
          message: '/workspace is not mounted in this namespace.',
          recoverable: false,
        ),
      );
    }

    if (rawVirtualPath.contains('\x00')) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message: 'io_spill path contains NUL byte and is rejected.',
          recoverable: false,
        ),
      );
    }

    final normalizedVirtualPath =
        rawVirtualPath.trim().replaceAll('\\', '/');
    for (final seg in normalizedVirtualPath.split('/')) {
      if (seg == '..' || seg == '.') {
        return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
          SyscallError(
            code: SyscallErrorCode.eacces,
            reason: 'IO_SPILL_ACCESS_DENIED',
            message:
                'io_spill path must not contain relative "." or ".." segments.',
            recoverable: false,
          ),
        );
      }
    }

    final match = _spillPathPattern.firstMatch(normalizedVirtualPath);
    if (match == null) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message:
              'Path is not a valid /workspace/.agent_os/io_spill/<session>/<file>.txt path.',
          recoverable: false,
        ),
      );
    }

    final callerSafeSessionId = callerSessionId == null
        ? ''
        : sanitizeSinglePathSegment(callerSessionId, fallback: '_');
    if (callerSafeSessionId.isEmpty || callerSafeSessionId == '_') {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_SESSION_UNAVAILABLE',
          message:
              'Caller session ID is unavailable; io_spill access is denied.',
          recoverable: false,
        ),
      );
    }

    final dirSession = match.group(1)!;
    final fileName = match.group(2)!;
    if (dirSession != callerSafeSessionId) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message:
              "Cross-session io_spill access is forbidden; only the caller session's own spill files may be read.",
          recoverable: false,
        ),
      );
    }

    final spillBackend = ioCapper.spillBackend;

    if (spillBackend is InMemoryPayloadSpillBackend) {
      final inMemory = spillBackend.spilledFiles[normalizedVirtualPath];
      if (inMemory == null) {
        return SyscallResult<FsOwnSessionIoSpillContent>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'FILE_NOT_FOUND',
            message: 'File "$normalizedVirtualPath" does not exist.',
            recoverable: true,
          ),
        );
      }
      final bytes = utf8.encode(inMemory);
      if (Utf8TextGuard.containsNulByte(bytes)) {
        return SyscallResult<FsOwnSessionIoSpillContent>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'BINARY_FILE',
            message:
                'File "$normalizedVirtualPath" appears to be binary (contains NUL byte).',
            recoverable: true,
          ),
        );
      }
      return SyscallResult<FsOwnSessionIoSpillContent>.success(
        FsOwnSessionIoSpillContent(
          virtualPath: normalizedVirtualPath,
          text: inMemory,
          bytes: bytes,
          sha256Hex: sha256.convert(bytes).toString(),
          modifiedUtc: _deterministicInMemoryModifiedUtc,
        ),
      );
    }

    if (spillBackend is NoopPayloadSpillBackend) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'IO_SPILL_NOT_AVAILABLE',
          message: 'Payload spilling is disabled for this session.',
          recoverable: false,
        ),
      );
    }

    // Host filesystem backend (Mode A / Mode B / Mode C).
    // Never fall back to effectiveNamespace.workspaceHostRoot (Mode C external targetWorkspaceDir).
    final spillRoot = _nonEmpty(
          spillBackend is FilePayloadSpillBackend
              ? spillBackend.workspaceHostRoot
              : null,
        ) ??
        _nonEmpty(ioCapper.workspaceHostRoot) ??
        _nonEmpty(spillStateRootDir);

    if (spillRoot == null) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ROOT_UNAVAILABLE',
          message:
              'Unable to resolve spill storage root directory for this session.',
          recoverable: false,
        ),
      );
    }

    final agentOsDir = p.normalize(p.join(spillRoot, '.agent_os'));
    final ioSpillDir = p.normalize(p.join(agentOsDir, 'io_spill'));
    final sessionSpillDir = p.normalize(p.join(ioSpillDir, callerSafeSessionId));
    final fileHostPath = p.normalize(p.join(sessionSpillDir, fileName));

    for (final dirPath in <String>[agentOsDir, ioSpillDir, sessionSpillDir]) {
      final dirErr = _verifyNonSymlinkDirectory(dirPath);
      if (dirErr != null) {
        return SyscallResult<FsOwnSessionIoSpillContent>.failure(dirErr);
      }
    }

    if (!p.isWithin(sessionSpillDir, fileHostPath)) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message:
              'Resolved io_spill path escapes the caller session spill directory.',
          recoverable: false,
        ),
      );
    }

    if (FileSystemEntity.isLinkSync(fileHostPath)) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message: 'Symlink io_spill target is forbidden.',
          recoverable: false,
        ),
      );
    }

    final fileType =
        FileSystemEntity.typeSync(fileHostPath, followLinks: false);
    if (fileType == FileSystemEntityType.notFound) {
      return SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'FILE_NOT_FOUND',
          message: 'File "$normalizedVirtualPath" does not exist.',
          recoverable: true,
        ),
      );
    }
    if (fileType != FileSystemEntityType.file) {
      return const SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message: 'io_spill target is not a regular file.',
          recoverable: false,
        ),
      );
    }

    final List<int> bytes;
    final FileStat stat;
    try {
      final file = File(fileHostPath);
      stat = await file.stat();
      bytes = await file.readAsBytes();
    } on FileSystemException catch (e) {
      return SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'FILE_READ_FAILED',
          message: 'Failed to read "$normalizedVirtualPath": ${e.message}',
          recoverable: false,
        ),
      );
    }

    if (Utf8TextGuard.containsNulByte(bytes)) {
      return SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_FILE',
          message:
              'File "$normalizedVirtualPath" appears to be binary (contains NUL byte).',
          recoverable: true,
        ),
      );
    }

    final String decoded;
    try {
      decoded = Utf8TextGuard.decodeStrictUtf8OrThrow(
        bytes,
        rejectNulByte: false,
      );
    } on FormatException {
      return SyscallResult<FsOwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_FILE',
          message:
              'File "$normalizedVirtualPath" is not valid UTF-8 text and cannot be read as lines.',
          recoverable: true,
        ),
      );
    }

    return SyscallResult<FsOwnSessionIoSpillContent>.success(
      FsOwnSessionIoSpillContent(
        virtualPath: normalizedVirtualPath,
        text: decoded,
        bytes: bytes,
        sha256Hex: sha256.convert(bytes).toString(),
        modifiedUtc: stat.modified.toUtc().toIso8601String(),
      ),
    );
  }

  static SyscallError? _verifyNonSymlinkDirectory(String dirPath) {
    if (FileSystemEntity.isLinkSync(dirPath)) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'IO_SPILL_ACCESS_DENIED',
        message: 'Symlink directory in io_spill hierarchy is forbidden.',
        recoverable: false,
      );
    }
    final type = FileSystemEntity.typeSync(dirPath, followLinks: false);
    if (type == FileSystemEntityType.notFound) {
      return const SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'FILE_NOT_FOUND',
        message: 'Own-session io_spill directory does not exist.',
        recoverable: true,
      );
    }
    if (type != FileSystemEntityType.directory) {
      return const SyscallError(
        code: SyscallErrorCode.eperm,
        reason: 'IO_SPILL_ACCESS_DENIED',
        message: 'Unexpected non-directory entity in io_spill hierarchy.',
        recoverable: false,
      );
    }
    return null;
  }

  static String? _nonEmpty(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
