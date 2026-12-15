import 'dart:typed_data';

import 'package:agent_wire/agent_wire.dart';

import '../syscall_error.dart';

/// 3-state model vision support classification used by 2-stage capability checks ([D-1701], [D-1712]).
enum VisionCapability {
  supported,
  unsupported,
  unknown,
}

/// Immutable content-addressed metadata reference to a validated, EXIF-stripped image blob ([D-1701]).
///
/// Never stores raw image bytes or base64 payloads inside Ring 0 IR.
final class ImageAttachmentRef {
  factory ImageAttachmentRef({
    required String mediaId,
    required String sha256,
    required String mimeType,
    required int byteLength,
    required int width,
    required int height,
    String sourceKind = 'inline_base64',
    String? caption,
    bool metadataStripped = true,
    int? exifOrientation,
  }) {
    final cleanId = mediaId.trim();
    if (!_mediaIdPattern.hasMatch(cleanId)) {
      throw FormatException('Invalid ImageAttachmentRef.mediaId "$mediaId".');
    }
    final cleanSha = sha256.trim();
    if (!_sha256LowerHexPattern.hasMatch(cleanSha)) {
      throw const FormatException(
        'ImageAttachmentRef.sha256 must be 64 lowercase hex characters.',
      );
    }
    if (!allowedMimeTypes.contains(mimeType)) {
      throw FormatException(
        'Unsupported ImageAttachmentRef.mimeType "$mimeType".',
      );
    }
    if (byteLength <= 0 || width <= 0 || height <= 0) {
      throw const FormatException(
        'ImageAttachmentRef byteLength, width, and height must be > 0.',
      );
    }
    final cleanSource = sourceKind.trim();
    if (cleanSource.isEmpty) {
      throw const FormatException(
        'ImageAttachmentRef.sourceKind must not be empty.',
      );
    }
    int? normalizedOrientation;
    if (exifOrientation != null) {
      if (exifOrientation < 1 || exifOrientation > 8) {
        throw FormatException(
          'ImageAttachmentRef.exifOrientation must be in 1..8 (got $exifOrientation).',
        );
      }
      // Orientation == 1 (normal top-left) is normalized to null per REQ-01 / REQ-05.
      normalizedOrientation = exifOrientation == 1 ? null : exifOrientation;
    }
    final cleanCaption =
        (caption == null || caption.trim().isEmpty) ? null : caption;
    return ImageAttachmentRef._(
      mediaId: cleanId,
      sha256: cleanSha,
      mimeType: mimeType,
      byteLength: byteLength,
      width: width,
      height: height,
      sourceKind: cleanSource,
      caption: cleanCaption,
      metadataStripped: metadataStripped,
      exifOrientation: normalizedOrientation,
    );
  }

  const ImageAttachmentRef._({
    required this.mediaId,
    required this.sha256,
    required this.mimeType,
    required this.byteLength,
    required this.width,
    required this.height,
    required this.sourceKind,
    required this.caption,
    required this.metadataStripped,
    required this.exifOrientation,
  });

  static const Set<String> allowedMimeTypes = <String>{
    'image/png',
    'image/jpeg',
    'image/webp',
  };

  static final RegExp _mediaIdPattern = RegExp(r'^img_[a-zA-Z0-9_-]{8,64}$');
  static final RegExp _sha256LowerHexPattern = RegExp(r'^[0-9a-f]{64}$');

  /// Validates whether [raw] is a 64-character lowercase hex SHA-256 digest.
  static bool isValidSha256(String raw) => _sha256LowerHexPattern.hasMatch(raw);

  /// Validates whether [raw] matches the canonical `img_...` identifier pattern.
  static bool isValidMediaId(String raw) => _mediaIdPattern.hasMatch(raw);

  /// Deterministically derives `mediaId` (`img_<first16HexOfSha256>`) from stripped blob SHA-256.
  static String deriveMediaIdFromSha256(String sha256LowerHex) {
    if (!_sha256LowerHexPattern.hasMatch(sha256LowerHex)) {
      throw FormatException('Invalid sha256 "$sha256LowerHex".');
    }
    return 'img_${sha256LowerHex.substring(0, 16)}';
  }

  /// Fixed canonical file extension for [mimeType] (`png` | `jpg` | `webp`).
  static String extensionForMimeType(String mimeType) {
    return switch (mimeType) {
      'image/png' => 'png',
      'image/jpeg' => 'jpg',
      'image/webp' => 'webp',
      _ => throw FormatException('Unsupported image mimeType "$mimeType".'),
    };
  }

  final String mediaId;
  final String sha256;
  final String mimeType;
  final int byteLength;
  final int width;
  final int height;
  final String sourceKind;
  final String? caption;
  final bool metadataStripped;

  /// Original EXIF Orientation (`2..8`) detected prior to metadata stripping, or `null` when `1`/absent.
  final int? exifOrientation;

  String get shortSha8 => sha256.substring(0, 8);
  String get fileExtension => extensionForMimeType(mimeType);
  String get blobFileName => '$sha256.$fileExtension';

  /// Redacts only free-text [caption] while preserving all structured identifiers and dimensions ([D-1710]).
  ImageAttachmentRef redactCaption(SecretRedactor redactor) {
    if (caption == null) {
      return this;
    }
    return ImageAttachmentRef._(
      mediaId: mediaId,
      sha256: sha256,
      mimeType: mimeType,
      byteLength: byteLength,
      width: width,
      height: height,
      sourceKind: sourceKind,
      caption: redactor.redactString(caption!),
      metadataStripped: metadataStripped,
      exifOrientation: exifOrientation,
    );
  }

  Map<String, dynamic> toJson() => <String, dynamic>{
        'mediaId': mediaId,
        'sha256': sha256,
        'mimeType': mimeType,
        'byteLength': byteLength,
        'width': width,
        'height': height,
        'sourceKind': sourceKind,
        if (caption != null) 'caption': caption,
        'metadataStripped': metadataStripped,
        if (exifOrientation != null) 'exifOrientation': exifOrientation,
      };

  factory ImageAttachmentRef.fromJson(Map<String, dynamic> json) {
    final mediaId = json['mediaId'];
    final sha256 = json['sha256'];
    final mimeType = json['mimeType'];
    final byteLength = json['byteLength'];
    final width = json['width'];
    final height = json['height'];
    final sourceKind = json['sourceKind'] ?? 'inline_base64';
    final caption = json['caption'];
    final metadataStripped = json['metadataStripped'] ?? true;
    final exifOrientation = json['exifOrientation'];

    if (mediaId is! String ||
        sha256 is! String ||
        mimeType is! String ||
        byteLength is! int ||
        width is! int ||
        height is! int ||
        sourceKind is! String ||
        (caption != null && caption is! String) ||
        metadataStripped is! bool ||
        (exifOrientation != null && exifOrientation is! int)) {
      throw const FormatException('Invalid ImageAttachmentRef JSON field types.');
    }
    return ImageAttachmentRef(
      mediaId: mediaId,
      sha256: sha256,
      mimeType: mimeType,
      byteLength: byteLength,
      width: width,
      height: height,
      sourceKind: sourceKind,
      caption: caption as String?,
      metadataStripped: metadataStripped,
      exifOrientation: exifOrientation as int?,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) {
      return true;
    }
    return other is ImageAttachmentRef &&
        other.mediaId == mediaId &&
        other.sha256 == sha256 &&
        other.mimeType == mimeType &&
        other.byteLength == byteLength &&
        other.width == width &&
        other.height == height &&
        other.sourceKind == sourceKind &&
        other.caption == caption &&
        other.metadataStripped == metadataStripped &&
        other.exifOrientation == exifOrientation;
  }

  @override
  int get hashCode => Object.hash(
        mediaId,
        sha256,
        mimeType,
        byteLength,
        width,
        height,
        sourceKind,
        caption,
        metadataStripped,
        exifOrientation,
      );
}

/// Formats the deterministic Segment 1 history stub line for [ref] ([D-1703]).
String formatImageAttachmentStub(ImageAttachmentRef ref) {
  final orientationSuffix = ref.exifOrientation != null
      ? ', exif_orientation: ${ref.exifOrientation}'
      : '';
  return '[ImageRef ${ref.mediaId}: ${ref.mimeType} ${ref.width}x${ref.height} '
      '(${ref.byteLength} bytes, sha256: ${ref.shortSha8}$orientationSuffix) '
      '— Visual content was projected on turn Step 1; binary omitted from history. '
      'Call sys_mem_pagein({"mediaId":"${ref.mediaId}"}) to re-inspect for 1 step.]';
}

/// Single validated blob write item passed to [MediaBlobStore.putBlobsBatch].
final class MediaBlobWriteItem {
  const MediaBlobWriteItem({
    required this.ref,
    required this.strippedBytes,
  });

  final ImageAttachmentRef ref;
  final Uint8List strippedBytes;
}

/// Host-I/O-free Ring 0 contract for context-scoped image blob persistence and resolution ([D-1701], [D-1702]).
abstract interface class MediaBlobStore {
  /// Atomically persists [items] under [contextId] after pre-validating context quota.
  /// On quota failure (`EDQUOT: MEDIA_QUOTA_EXCEEDED`) or I/O failure, writes `0` net-new files.
  Future<SyscallResult<List<ImageAttachmentRef>>> putBlobsBatch({
    required String contextId,
    required List<MediaBlobWriteItem> items,
  });

  /// Convenience single-blob wrapper delegating to [putBlobsBatch].
  Future<SyscallResult<ImageAttachmentRef>> putBlob({
    required String contextId,
    required MediaBlobWriteItem item,
  });

  /// Reads raw stripped bytes for ([contextId], [sha256], [mimeType]), returning
  /// `ENOENT: MEDIA_BLOB_NOT_FOUND` if missing or `EPERM` on symlink/boundary violation.
  Future<SyscallResult<Uint8List>> readBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  });

  /// Checks whether the backing blob exists and passes boundary/non-symlink checks.
  Future<SyscallResult<bool>> existsBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  });
}

/// Default fail-safe [MediaBlobStore] returning `EIO: MEDIA_BLOB_STORE_UNAVAILABLE` ([D-1701]).
class NoopMediaBlobStore implements MediaBlobStore {
  const NoopMediaBlobStore();

  static const SyscallError _unavailableError = SyscallError(
    code: SyscallErrorCode.eio,
    reason: 'MEDIA_BLOB_STORE_UNAVAILABLE',
    message: 'MediaBlobStore is not configured.',
    recoverable: false,
  );

  @override
  Future<SyscallResult<List<ImageAttachmentRef>>> putBlobsBatch({
    required String contextId,
    required List<MediaBlobWriteItem> items,
  }) async {
    return const SyscallResult<List<ImageAttachmentRef>>.failure(
      _unavailableError,
    );
  }

  @override
  Future<SyscallResult<ImageAttachmentRef>> putBlob({
    required String contextId,
    required MediaBlobWriteItem item,
  }) async {
    return const SyscallResult<ImageAttachmentRef>.failure(_unavailableError);
  }

  @override
  Future<SyscallResult<Uint8List>> readBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    return const SyscallResult<Uint8List>.failure(_unavailableError);
  }

  @override
  Future<SyscallResult<bool>> existsBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    return const SyscallResult<bool>.success(false);
  }
}

/// Host-I/O-free in-memory [MediaBlobStore] with per-context net-new batch quota checks ([D-1701]).
class InMemoryMediaBlobStore implements MediaBlobStore {
  InMemoryMediaBlobStore({
    this.maxBytesPerContext = defaultMaxBytesPerContext,
    this.maxBlobsPerContext = defaultMaxBlobsPerContext,
  });

  /// Default per-context storage quota: 100 MiB.
  static const int defaultMaxBytesPerContext = 104857600;

  /// Default per-context blob count quota: 50 blobs.
  static const int defaultMaxBlobsPerContext = 50;

  final int maxBytesPerContext;
  final int maxBlobsPerContext;

  final Map<String, Map<String, Uint8List>> _contexts =
      <String, Map<String, Uint8List>>{};

  @override
  Future<SyscallResult<List<ImageAttachmentRef>>> putBlobsBatch({
    required String contextId,
    required List<MediaBlobWriteItem> items,
  }) async {
    final normalizedContext = contextId.trim();
    if (normalizedContext.isEmpty) {
      return const SyscallResult<List<ImageAttachmentRef>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CONTEXT_ID',
          message: 'contextId must not be empty.',
          recoverable: false,
        ),
      );
    }

    final existingMap =
        _contexts[normalizedContext] ?? const <String, Uint8List>{};
    final existingCount = existingMap.length;
    var existingTotalBytes = 0;
    for (final bytes in existingMap.values) {
      existingTotalBytes += bytes.length;
    }

    final netNewByFileName = <String, Uint8List>{};
    var netNewBytes = 0;
    for (final item in items) {
      final fileName = item.ref.blobFileName;
      if (existingMap.containsKey(fileName) ||
          netNewByFileName.containsKey(fileName)) {
        continue;
      }
      netNewByFileName[fileName] = Uint8List.fromList(item.strippedBytes);
      netNewBytes += item.strippedBytes.length;
    }

    final nextCount = existingCount + netNewByFileName.length;
    final nextTotalBytes = existingTotalBytes + netNewBytes;
    if (nextCount > maxBlobsPerContext || nextTotalBytes > maxBytesPerContext) {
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

    if (netNewByFileName.isNotEmpty) {
      final targetMap = _contexts.putIfAbsent(
        normalizedContext,
        () => <String, Uint8List>{},
      );
      targetMap.addAll(netNewByFileName);
    }

    return SyscallResult<List<ImageAttachmentRef>>.success(
      List<ImageAttachmentRef>.unmodifiable(
        items.map((item) => item.ref),
      ),
    );
  }

  @override
  Future<SyscallResult<ImageAttachmentRef>> putBlob({
    required String contextId,
    required MediaBlobWriteItem item,
  }) async {
    final batchResult = await putBlobsBatch(
      contextId: contextId,
      items: <MediaBlobWriteItem>[item],
    );
    if (!batchResult.ok) {
      return SyscallResult<ImageAttachmentRef>.failure(batchResult.error!);
    }
    return SyscallResult<ImageAttachmentRef>.success(batchResult.value!.first);
  }

  @override
  Future<SyscallResult<Uint8List>> readBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    final fileName = _resolveValidatedFileName(
      contextId: contextId,
      sha256: sha256,
      mimeType: mimeType,
    );
    if (!fileName.ok) {
      return SyscallResult<Uint8List>.failure(fileName.error!);
    }
    final bytes = _contexts[contextId.trim()]?[fileName.value!];
    if (bytes == null) {
      return SyscallResult<Uint8List>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'MEDIA_BLOB_NOT_FOUND',
          message: 'Image blob "${fileName.value!}" was not found.',
          recoverable: true,
        ),
      );
    }
    return SyscallResult<Uint8List>.success(Uint8List.fromList(bytes));
  }

  @override
  Future<SyscallResult<bool>> existsBlob({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) async {
    final fileName = _resolveValidatedFileName(
      contextId: contextId,
      sha256: sha256,
      mimeType: mimeType,
    );
    if (!fileName.ok) {
      return SyscallResult<bool>.failure(fileName.error!);
    }
    final exists = _contexts[contextId.trim()]?.containsKey(fileName.value!) ??
        false;
    return SyscallResult<bool>.success(exists);
  }

  /// Removes a single blob in unit tests without using forbidden Ring 0 method names ([D-1701]).
  bool removeBlobForTest({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) {
    final fileName = _resolveValidatedFileName(
      contextId: contextId,
      sha256: sha256,
      mimeType: mimeType,
    );
    if (!fileName.ok) {
      return false;
    }
    final removed = _contexts[contextId.trim()]?.remove(fileName.value!);
    return removed != null;
  }

  /// Clears all stored blobs across all contexts in unit tests.
  void clearAllForTest() {
    _contexts.clear();
  }

  /// Returns the number of stored blobs under [contextId] for unit test assertions.
  int blobCountForTest(String contextId) =>
      _contexts[contextId.trim()]?.length ?? 0;

  /// Returns total stored bytes under [contextId] for unit test assertions.
  int totalBytesForTest(String contextId) {
    final map = _contexts[contextId.trim()];
    if (map == null) {
      return 0;
    }
    var total = 0;
    for (final bytes in map.values) {
      total += bytes.length;
    }
    return total;
  }

  static SyscallResult<String> _resolveValidatedFileName({
    required String contextId,
    required String sha256,
    required String mimeType,
  }) {
    if (contextId.trim().isEmpty) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CONTEXT_ID',
          message: 'contextId must not be empty.',
          recoverable: false,
        ),
      );
    }
    if (!ImageAttachmentRef.isValidSha256(sha256) ||
        !ImageAttachmentRef.allowedMimeTypes.contains(mimeType)) {
      return const SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MEDIA_REF',
          message: 'Invalid sha256 or unsupported mimeType.',
          recoverable: false,
        ),
      );
    }
    final ext = ImageAttachmentRef.extensionForMimeType(mimeType);
    return SyscallResult<String>.success('$sha256.$ext');
  }
}
