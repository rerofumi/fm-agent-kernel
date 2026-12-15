import 'dart:io';
import 'dart:typed_data';

import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../audit/file_audit_log_sink.dart';
import '../common/async_mutex.dart';
import '../common/atomic_file_writer.dart';
import '../common/host_path_utils.dart';

/// Host-filesystem [MediaBlobStore] persisting validated, EXIF-stripped image blobs
/// under `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>` ([D-1702]).
///
/// Security and reliability guarantees:
/// - `stateRootDir` anchored (Mode B/C -> `agentHomeDir`, Mode A -> `targetWorkspaceDir`).
/// - Deterministic, collision-free, single-segment `<encodedContextId>` via [SessionKey.encodeContextDirectoryName].
/// - Fail-Closed path boundary and symlink/junction checks on every read, exists, and write.
/// - Ledgerless per-context net-new batch quota (`100 MiB` / `50` blobs) serialized by per-context [AsyncMutex].
/// - Atomic writes with `.tmp` cleanup and rollback on partial batch failure.
class FileMediaBlobStore implements MediaBlobStore {
  FileMediaBlobStore({
    required String stateRootDir,
    this.maxBytesPerContext = defaultMaxBytesPerContext,
    this.maxBlobsPerContext = defaultMaxBlobsPerContext,
  }) : stateRootDir = HostPathUtils.normalizePath(
          stateRootDir.trim(),
          makeAbsolute: true,
        ) {
    if (stateRootDir.trim().isEmpty) {
      throw ArgumentError.value(
        stateRootDir,
        'stateRootDir',
        'FileMediaBlobStore requires a non-empty stateRootDir.',
      );
    }
  }

  /// Default per-context storage quota: 100 MiB.
  static const int defaultMaxBytesPerContext = 104857600;

  /// Default per-context blob count quota: 50 blobs.
  static const int defaultMaxBlobsPerContext = 50;

  static final RegExp _canonicalBlobFileNamePattern =
      RegExp(r'^[0-9a-f]{64}\.(png|jpg|webp)$');

  /// Shared per-context mutex registry serializing concurrent writes to the same context directory.
  static final Map<String, AsyncMutex> _contextMutexes =
      <String, AsyncMutex>{};

  final String stateRootDir;
  final int maxBytesPerContext;
  final int maxBlobsPerContext;

  /// `<stateRootDir>/.agent_os` directory path.
  String get dotAgentOsDir =>
      p.normalize(p.absolute(p.join(stateRootDir, '.agent_os')));

  /// `<stateRootDir>/.agent_os/media` root directory path.
  String get mediaRootDir =>
      p.normalize(p.absolute(p.join(stateRootDir, '.agent_os', 'media')));

  /// Resolves `<stateRootDir>/.agent_os/media/<encodedContextId>`.
  String contextDirPath(String contextId) {
    final encoded = SessionKey.encodeContextDirectoryName(contextId);
    return p.normalize(p.join(mediaRootDir, encoded));
  }

  /// Resolves `<stateRootDir>/.agent_os/media/<encodedContextId>/<sha256>.<ext>`.
  String blobFilePath({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) {
    final ext = ImageAttachmentRef.extensionForMimeType(mimeType);
    return p.normalize(p.join(contextDirPath(contextId), '$sha256.$ext'));
  }

  AsyncMutex _mutexForContextDir(String contextDir) {
    final key = HostPathUtils.platformKey(contextDir);
    return _contextMutexes.putIfAbsent(key, AsyncMutex.new);
  }

  @override
  Future<SyscallResult<List<ImageAttachmentRef>>> putBlobsBatch({
    required String contextId,
    required List<MediaBlobWriteItem> items,
  }) async {
    final contextDirRes = _resolveSafeContextDir(contextId);
    if (!contextDirRes.ok) {
      return SyscallResult<List<ImageAttachmentRef>>.failure(
        contextDirRes.error!,
      );
    }
    final contextDir = contextDirRes.value!;

    // Pre-validate every item's ref and target path before acquiring I/O resources.
    for (final item in items) {
      final pathRes = _resolveSafeBlobPath(
        contextId: contextId,
        sha256: item.ref.sha256,
        mimeType: item.ref.mimeType,
      );
      if (!pathRes.ok) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(pathRes.error!);
      }
    }

    final mutex = _mutexForContextDir(contextDir);
    return mutex.synchronized(() async {
      final dirLinkCheck = _verifyDirectoryChainNoSymlinks(contextDir);
      if (!dirLinkCheck.ok) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          dirLinkCheck.error!,
        );
      }

      // Ledgerless scan of existing canonical blobs in contextDir.
      final existingByName = <String, int>{};
      var existingCount = 0;
      var existingTotalBytes = 0;
      final dir = Directory(contextDir);
      if (dir.existsSync()) {
        try {
          for (final entity in dir.listSync(followLinks: false)) {
            if (FileSystemEntity.isLinkSync(entity.path)) {
              return const SyscallResult<List<ImageAttachmentRef>>.failure(
                SyscallError(
                  code: SyscallErrorCode.eperm,
                  reason: 'MEDIA_SYMLINK_DENIED',
                  message:
                      'Refusing to operate on media directory containing a symbolic link.',
                  recoverable: false,
                ),
              );
            }
            final name = p.basename(entity.path);
            if (name.contains('.tmp.')) {
              continue;
            }
            if (!_canonicalBlobFileNamePattern.hasMatch(name)) {
              continue;
            }
            if (entity is! File) {
              continue;
            }
            final stat = FileStat.statSync(entity.path);
            if (stat.type != FileSystemEntityType.file) {
              continue;
            }
            existingByName[name] = stat.size;
            existingCount += 1;
            existingTotalBytes += stat.size;
          }
        } on FileSystemException catch (e) {
          return SyscallResult<List<ImageAttachmentRef>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'MEDIA_QUOTA_SCAN_FAILED',
              message: 'Failed to scan context media directory: ${e.message}',
              recoverable: false,
            ),
          );
        }
      }

      // Deduplicate batch by canonical blob filename and compute net-new delta.
      final netNewItems = <MediaBlobWriteItem>[];
      final seenNetNewNames = <String>{};
      var netNewBytes = 0;
      for (final item in items) {
        final fileName = item.ref.blobFileName;
        if (existingByName.containsKey(fileName) ||
            !seenNetNewNames.add(fileName)) {
          continue;
        }
        netNewItems.add(item);
        netNewBytes += item.strippedBytes.length;
      }

      final nextCount = existingCount + netNewItems.length;
      final nextTotalBytes = existingTotalBytes + netNewBytes;
      if (nextCount > maxBlobsPerContext ||
          nextTotalBytes > maxBytesPerContext) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.edquot,
            reason: 'MEDIA_QUOTA_EXCEEDED',
            message:
                'Context media quota exceeded ($nextCount/$maxBlobsPerContext blobs, '
                '$nextTotalBytes/$maxBytesPerContext bytes).',
            recoverable: false,
          ),
        );
      }

      if (netNewItems.isEmpty) {
        return SyscallResult<List<ImageAttachmentRef>>.success(
          List<ImageAttachmentRef>.unmodifiable(items.map((e) => e.ref)),
        );
      }

      // Persist net-new blobs atomically; roll back newly created files on failure.
      final writtenPaths = <String>[];
      try {
        ensureAgentOsGitignoreSync(stateRootDir);
        final postGitignoreCheck = _verifyDirectoryChainNoSymlinks(contextDir);
        if (!postGitignoreCheck.ok) {
          return SyscallResult<List<ImageAttachmentRef>>.failure(
            postGitignoreCheck.error!,
          );
        }
        await dir.create(recursive: true);

        for (final item in netNewItems) {
          final targetPath = p.normalize(
            p.join(contextDir, item.ref.blobFileName),
          );
          if (!p.isWithin(contextDir, targetPath)) {
            _rollbackWrittenFiles(writtenPaths);
            return const SyscallResult<List<ImageAttachmentRef>>.failure(
              SyscallError(
                code: SyscallErrorCode.eperm,
                reason: 'MEDIA_PATH_ESCAPE',
                message: 'Media blob path escapes context media directory.',
                recoverable: false,
              ),
            );
          }
          if (FileSystemEntity.isLinkSync(targetPath)) {
            _rollbackWrittenFiles(writtenPaths);
            return const SyscallResult<List<ImageAttachmentRef>>.failure(
              SyscallError(
                code: SyscallErrorCode.eperm,
                reason: 'MEDIA_SYMLINK_DENIED',
                message: 'Refusing to write image blob to a symbolic link.',
                recoverable: false,
              ),
            );
          }
          await AtomicFileWriter.writeBytesAtomic(
            targetPath,
            item.strippedBytes,
            createParentDirs: false,
          );
          writtenPaths.add(targetPath);
        }
      } on FileSystemException catch (e) {
        _rollbackWrittenFiles(writtenPaths);
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'MEDIA_WRITE_FAILED',
            message: 'Failed to persist image blob: ${e.message}',
            recoverable: false,
          ),
        );
      } catch (e) {
        _rollbackWrittenFiles(writtenPaths);
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'MEDIA_WRITE_FAILED',
            message: 'Failed to persist image blob: $e',
            recoverable: false,
          ),
        );
      }

      return SyscallResult<List<ImageAttachmentRef>>.success(
        List<ImageAttachmentRef>.unmodifiable(items.map((e) => e.ref)),
      );
    });
  }

  @override
  Future<SyscallResult<ImageAttachmentRef>> putBlob({
    required String contextId,
    required MediaBlobWriteItem item,
  }) async {
    final batchRes = await putBlobsBatch(
      contextId: contextId,
      items: <MediaBlobWriteItem>[item],
    );
    if (!batchRes.ok) {
      return SyscallResult<ImageAttachmentRef>.failure(batchRes.error!);
    }
    return SyscallResult<ImageAttachmentRef>.success(batchRes.value!.first);
  }

  @override
  Future<SyscallResult<Uint8List>> readBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    final resolved = _resolveSafeBlobPath(
      contextId: contextId,
      sha256: sha256,
      mimeType: mimeType,
    );
    if (!resolved.ok) {
      return SyscallResult<Uint8List>.failure(resolved.error!);
    }
    final target = resolved.value!;
    final safetyCheck = _verifyBlobPathSafety(
      contextDir: target.contextDir,
      blobPath: target.blobPath,
      requireRegularFileIfPresent: true,
    );
    if (!safetyCheck.ok) {
      return SyscallResult<Uint8List>.failure(safetyCheck.error!);
    }

    final file = File(target.blobPath);
    if (!file.existsSync()) {
      return SyscallResult<Uint8List>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'MEDIA_BLOB_NOT_FOUND',
          message: 'Image blob "${p.basename(target.blobPath)}" was not found.',
          recoverable: true,
        ),
      );
    }

    try {
      final bytes = await file.readAsBytes();
      return SyscallResult<Uint8List>.success(bytes);
    } on FileSystemException catch (e) {
      return SyscallResult<Uint8List>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MEDIA_READ_FAILED',
          message: 'Failed to read image blob: ${e.message}',
          recoverable: true,
        ),
      );
    }
  }

  @override
  Future<SyscallResult<bool>> existsBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    final resolved = _resolveSafeBlobPath(
      contextId: contextId,
      sha256: sha256,
      mimeType: mimeType,
    );
    if (!resolved.ok) {
      return SyscallResult<bool>.failure(resolved.error!);
    }
    final target = resolved.value!;
    final safetyCheck = _verifyBlobPathSafety(
      contextDir: target.contextDir,
      blobPath: target.blobPath,
      requireRegularFileIfPresent: true,
    );
    if (!safetyCheck.ok) {
      return SyscallResult<bool>.failure(safetyCheck.error!);
    }
    final stat = FileStat.statSync(target.blobPath);
    return SyscallResult<bool>.success(stat.type == FileSystemEntityType.file);
  }

  SyscallResult<String> _resolveSafeContextDir(String contextId) {
    final trimmed = contextId.trim();
    if (trimmed.isEmpty) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CONTEXT_ID',
          message: 'contextId must not be empty.',
          recoverable: false,
        ),
      );
    }
    final encoded = SessionKey.encodeContextDirectoryName(trimmed);
    final mediaRoot = mediaRootDir;
    final contextDir = p.normalize(p.join(mediaRoot, encoded));
    if (!p.isWithin(mediaRoot, contextDir)) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MEDIA_PATH_ESCAPE',
          message: 'Context media directory escapes media root.',
          recoverable: false,
        ),
      );
    }
    return SyscallResult<String>.success(contextDir);
  }

  SyscallResult<({String contextDir, String blobPath})> _resolveSafeBlobPath({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) {
    if (!ImageAttachmentRef.isValidSha256(sha256) ||
        !ImageAttachmentRef.allowedMimeTypes.contains(mimeType)) {
      return const SyscallResult<({String contextDir, String blobPath})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MEDIA_REF',
          message: 'Invalid sha256 or unsupported image mimeType.',
          recoverable: false,
        ),
      );
    }
    final contextDirRes = _resolveSafeContextDir(contextId);
    if (!contextDirRes.ok) {
      return SyscallResult<({String contextDir, String blobPath})>.failure(
        contextDirRes.error!,
      );
    }
    final contextDir = contextDirRes.value!;
    final ext = ImageAttachmentRef.extensionForMimeType(mimeType);
    final blobPath = p.normalize(p.join(contextDir, '$sha256.$ext'));
    if (!p.isWithin(mediaRootDir, contextDir) ||
        !p.isWithin(contextDir, blobPath)) {
      return const SyscallResult<({String contextDir, String blobPath})>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MEDIA_PATH_ESCAPE',
          message: 'Media blob path escapes context media directory.',
          recoverable: false,
        ),
      );
    }
    return SyscallResult<({String contextDir, String blobPath})>.success(
      (contextDir: contextDir, blobPath: blobPath),
    );
  }

  SyscallResult<void> _verifyDirectoryChainNoSymlinks(String contextDir) {
    final checks = <String>[dotAgentOsDir, mediaRootDir, contextDir];
    for (final path in checks) {
      if (FileSystemEntity.isLinkSync(path)) {
        return const SyscallResult<void>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'MEDIA_SYMLINK_DENIED',
            message: 'Symbolic link or junction is not allowed in media path.',
            recoverable: false,
          ),
        );
      }
      final entityType = FileSystemEntity.typeSync(path, followLinks: false);
      if (entityType != FileSystemEntityType.notFound &&
          entityType != FileSystemEntityType.directory) {
        return const SyscallResult<void>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'MEDIA_SYMLINK_DENIED',
            message: 'Non-directory entry found in media directory hierarchy.',
            recoverable: false,
          ),
        );
      }
    }
    return const SyscallResult<void>.success(null);
  }

  SyscallResult<void> _verifyBlobPathSafety({
    required String contextDir,
    required String blobPath,
    required bool requireRegularFileIfPresent,
  }) {
    final dirCheck = _verifyDirectoryChainNoSymlinks(contextDir);
    if (!dirCheck.ok) {
      return dirCheck;
    }
    if (FileSystemEntity.isLinkSync(blobPath)) {
      return const SyscallResult<void>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MEDIA_SYMLINK_DENIED',
          message: 'Symbolic link or junction is not allowed for image blob.',
          recoverable: false,
        ),
      );
    }
    if (requireRegularFileIfPresent) {
      final linkType = FileSystemEntity.typeSync(blobPath, followLinks: false);
      if (linkType == FileSystemEntityType.link) {
        return const SyscallResult<void>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'MEDIA_SYMLINK_DENIED',
            message: 'Symbolic link is not allowed for image blob.',
            recoverable: false,
          ),
        );
      }
      if (linkType != FileSystemEntityType.notFound) {
        final stat = FileStat.statSync(blobPath);
        if (stat.type != FileSystemEntityType.file) {
          return const SyscallResult<void>.failure(
            SyscallError(
              code: SyscallErrorCode.eperm,
              reason: 'MEDIA_SYMLINK_DENIED',
              message: 'Image blob path is not a regular file.',
              recoverable: false,
            ),
          );
        }
      }
    }
    return const SyscallResult<void>.success(null);
  }

  static void _rollbackWrittenFiles(List<String> writtenPaths) {
    for (final path in writtenPaths) {
      try {
        final file = File(path);
        if (file.existsSync()) {
          file.deleteSync();
        }
      } catch (_) {
        // Best-effort rollback of newly written files.
      }
    }
  }
}
