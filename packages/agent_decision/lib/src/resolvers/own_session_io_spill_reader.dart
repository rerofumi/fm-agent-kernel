import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show ServiceCommandBindingContext;
import 'package:path/path.dart' as p;

/// Result returned by [OwnSessionIoSpillReader.readOwnSpillFile] ([D-3008]).
final class OwnSessionIoSpillContent {
  const OwnSessionIoSpillContent({
    required this.virtualPath,
    required this.text,
    required this.byteLength,
  });

  final String virtualPath;
  final String text;
  final int byteLength;
}

/// Strictly bounded reader for a caller session's own `io_spill` files without
/// loosening Ring 0 `VfsPathNormalizer.protectedSegments` (`.agent_os`) ([D-3008] §3.1(2)).
final class OwnSessionIoSpillReader {
  const OwnSessionIoSpillReader._();

  static final RegExp _spillPathPattern = RegExp(
    r'^/workspace/\.agent_os/io_spill/([^/]+)/([A-Za-z0-9._-]+\.txt)$',
  );

  /// Reads an own-session `io_spill` file at [rawVirtualPath] for [execContext].
  ///
  /// Enforces:
  /// 1. Strict virtual path match `/workspace/.agent_os/io_spill/<callerSafeSessionId>/<file>.txt`
  ///    with zero `..`, `.`, or NUL bytes.
  /// 2. Exact match between `<dirSession>` and `sanitizeSinglePathSegment(execContext.context.sessionId)`.
  /// 3. Backend-accurate resolution matching `BootstrapDriverWiring.wire`:
  ///    - `InMemoryPayloadSpillBackend`: reads from `spilledFiles[normalizedVirtualPath]`.
  ///    - `NoopPayloadSpillBackend`: Fail-Closed `ENOENT: IO_SPILL_NOT_AVAILABLE`.
  ///    - `FilePayloadSpillBackend` / host file backend: resolves root from
  ///      `spillBackend.workspaceHostRoot ?? ioCapper.workspaceHostRoot ?? executionRoots.stateRootDir`
  ///      (never `targetWorkspaceDir` in Mode C), verifies all 4 levels are non-symlink
  ///      entities with expected directory/file types and `p.isWithin`, then enforces
  ///      [maxBytes] and strict UTF-8 / non-NUL decoding via [Utf8TextGuard].
  static SyscallResult<OwnSessionIoSpillContent> readOwnSpillFile({
    required ServiceCommandBindingContext sessionContext,
    required SyscallExecutionContext execContext,
    required String rawVirtualPath,
    required int maxBytes,
  }) {
    if (rawVirtualPath.contains('\x00')) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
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
    final segments = normalizedVirtualPath.split('/');
    for (final seg in segments) {
      if (seg == '..' || seg == '.') {
        return const SyscallResult<OwnSessionIoSpillContent>.failure(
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

    final callerSafeSessionId = sanitizeSinglePathSegment(
      execContext.context.sessionId,
      fallback: '_',
    );
    if (callerSafeSessionId.isEmpty || callerSafeSessionId == '_') {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_SESSION_UNAVAILABLE',
          message:
              'Caller session ID is unavailable; io_spill access is denied.',
          recoverable: false,
        ),
      );
    }

    final match = _spillPathPattern.firstMatch(normalizedVirtualPath);
    if (match == null) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message:
              'Path is not a valid /workspace/.agent_os/io_spill/<session>/<file>.txt path.',
          recoverable: false,
        ),
      );
    }

    final dirSession = match.group(1)!;
    final fileName = match.group(2)!;
    if (dirSession != callerSafeSessionId) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message:
              'Cross-session io_spill access is forbidden; only the caller session\'s own spill files may be read.',
          recoverable: false,
        ),
      );
    }

    final ioCapper = sessionContext.bootstrap.ioCapper;
    final spillBackend = ioCapper.spillBackend;

    if (spillBackend is InMemoryPayloadSpillBackend) {
      final inMemory = spillBackend.spilledFiles[normalizedVirtualPath];
      if (inMemory == null) {
        return SyscallResult<OwnSessionIoSpillContent>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'IO_SPILL_NOT_FOUND',
            message:
                'Own-session io_spill file "$normalizedVirtualPath" was not found.',
            recoverable: false,
          ),
        );
      }
      final bytes = utf8.encode(inMemory);
      if (bytes.length > maxBytes) {
        return SyscallResult<OwnSessionIoSpillContent>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'PAYLOAD_TOO_LARGE',
            message:
                'io_spill file "$normalizedVirtualPath" (${bytes.length} bytes) exceeds limit ($maxBytes bytes).',
            recoverable: false,
          ),
        );
      }
      if (Utf8TextGuard.containsNulByte(bytes)) {
        return const SyscallResult<OwnSessionIoSpillContent>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'BINARY_OR_INVALID_UTF8',
            message: 'io_spill payload contains NUL bytes and is rejected.',
            recoverable: false,
          ),
        );
      }
      return SyscallResult<OwnSessionIoSpillContent>.success(
        OwnSessionIoSpillContent(
          virtualPath: normalizedVirtualPath,
          text: inMemory,
          byteLength: bytes.length,
        ),
      );
    }

    if (spillBackend is NoopPayloadSpillBackend) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'IO_SPILL_NOT_AVAILABLE',
          message: 'Payload spilling is disabled for this session.',
          recoverable: false,
        ),
      );
    }

    // Host filesystem backend (Mode A / Mode B / Mode C).
    // IMPORTANT ([D-3008] RV-001): Never use Mode C external targetWorkspaceDir
    // as the spill root; always follow FilePayloadSpillBackend -> IoPayloadCapper
    // -> ExecutionRoots.stateRootDir.
    final spillRoot = _nonEmpty(
          spillBackend is FilePayloadSpillBackend
              ? spillBackend.workspaceHostRoot
              : null,
        ) ??
        _nonEmpty(ioCapper.workspaceHostRoot) ??
        _nonEmpty(sessionContext.bootstrap.executionRoots.stateRootDir);

    if (spillRoot == null) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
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
        return SyscallResult<OwnSessionIoSpillContent>.failure(dirErr);
      }
    }

    if (!p.isWithin(sessionSpillDir, fileHostPath)) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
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
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message: 'Symlink io_spill target is forbidden.',
          recoverable: false,
        ),
      );
    }

    final fileType = FileSystemEntity.typeSync(fileHostPath, followLinks: false);
    if (fileType == FileSystemEntityType.notFound) {
      return SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'IO_SPILL_NOT_FOUND',
          message:
              'Own-session io_spill file "$normalizedVirtualPath" was not found.',
          recoverable: false,
        ),
      );
    }
    if (fileType != FileSystemEntityType.file) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'IO_SPILL_ACCESS_DENIED',
          message: 'io_spill target is not a regular file.',
          recoverable: false,
        ),
      );
    }

    final file = File(fileHostPath);
    final FileStat stat;
    try {
      stat = file.statSync();
    } on FileSystemException catch (e) {
      return SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'IO_SPILL_READ_ERROR',
          message: 'Failed to inspect io_spill file: ${e.message}',
          recoverable: false,
        ),
      );
    }

    if (stat.size > maxBytes) {
      return SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PAYLOAD_TOO_LARGE',
          message:
              'io_spill file "$normalizedVirtualPath" (${stat.size} bytes) exceeds limit ($maxBytes bytes).',
          recoverable: false,
        ),
      );
    }

    final List<int> bytes;
    try {
      bytes = file.readAsBytesSync();
    } on FileSystemException catch (e) {
      return SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'IO_SPILL_READ_ERROR',
          message: 'Failed to read io_spill file: ${e.message}',
          recoverable: false,
        ),
      );
    }

    if (bytes.length > maxBytes) {
      return SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PAYLOAD_TOO_LARGE',
          message:
              'io_spill file "$normalizedVirtualPath" (${bytes.length} bytes) exceeds limit ($maxBytes bytes).',
          recoverable: false,
        ),
      );
    }

    final decoded = Utf8TextGuard.tryDecodeStrictUtf8(
      bytes,
      rejectNulByte: true,
    );
    if (decoded == null) {
      return const SyscallResult<OwnSessionIoSpillContent>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_OR_INVALID_UTF8',
          message: 'io_spill file is binary or invalid UTF-8.',
          recoverable: false,
        ),
      );
    }

    return SyscallResult<OwnSessionIoSpillContent>.success(
      OwnSessionIoSpillContent(
        virtualPath: normalizedVirtualPath,
        text: decoded,
        byteLength: bytes.length,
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
        reason: 'IO_SPILL_NOT_FOUND',
        message: 'Own-session io_spill directory does not exist.',
        recoverable: false,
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
