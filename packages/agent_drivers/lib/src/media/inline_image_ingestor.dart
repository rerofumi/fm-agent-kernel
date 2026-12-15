import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';

import 'pure_dart_image_sanitizer.dart';

/// Raw inline image input block accepted from ACP `session/prompt` or `_fm_agent_os/group_chat_send` ([D-1709]).
final class InlineImageInput {
  const InlineImageInput({
    this.mimeType,
    this.data,
    this.uri,
    this.caption,
    this.sourceKind = 'inline_base64',
  });

  /// Constructs an [InlineImageInput] from an untrusted JSON map block.
  factory InlineImageInput.fromRawBlock(
    Map<String, dynamic> block, {
    String sourceKind = 'inline_base64',
  }) {
    Object? rawUri = block['uri'];
    if (rawUri == null && block['resource'] is Map) {
      rawUri = (block['resource'] as Map)['uri'];
    }
    final rawCaption = block['caption'];
    return InlineImageInput(
      mimeType: block['mimeType'],
      data: block['data'],
      uri: rawUri,
      caption: rawCaption is String ? rawCaption : null,
      sourceKind: sourceKind,
    );
  }

  final Object? mimeType;
  final Object? data;
  final Object? uri;
  final String? caption;
  final String sourceKind;
}

/// Unified OOM-safe inline base64 image validator, sanitizer, and atomic batch ingestor ([D-1709]).
///
/// Enforces validation order 1..8 before writing any bytes to [blobStore]:
/// 1. Per-turn image count (`1..4`)
/// 2. `uri` rejection (`EINVAL: IMAGE_URI_NOT_SUPPORTED`)
/// 3. Declared MIME whitelist (`image/png`, `image/jpeg`, `image/webp`)
/// 4. `data:` prefix rejection (`EINVAL: INVALID_IMAGE_BASE64`)
/// 5. Pre-`base64Decode` raw/clean character length & charset OOM guards (`7,340,032` / `6,990,508` / `16,777,216`)
/// 6. Post-decode byte limits (`5 MiB` per image / `12 MiB` per turn)
/// 7. Pure-Dart container signature, dimension (`1..4096`, `<= 16 MP`, `<= 20:1`), and lossless EXIF/metadata stripping
/// 8. Single atomic [MediaBlobStore.putBlobsBatch] call after all items pass
class InlineImageIngestor {
  InlineImageIngestor({
    required this.blobStore,
    SecretRedactor? redactor,
  }) : redactor = redactor ?? SecretRedactor();

  static const int maxImagesPerTurn = 4;
  static const int maxRawBase64CharsPerImage = 7340032;
  static const int maxCleanBase64CharsPerImage = 6990508;
  static const int maxTotalCleanBase64CharsPerTurn = 16777216;
  static const int maxDecodedBytesPerImage = 5242880; // 5 MiB
  static const int maxTotalDecodedBytesPerTurn = 12582912; // 12 MiB

  final MediaBlobStore blobStore;
  final SecretRedactor redactor;

  /// Validates, strips EXIF/metadata, and atomically persists [inputs] under [contextId].
  ///
  /// Never echoes raw base64 input in any error message ([D-1710]).
  Future<SyscallResult<List<ImageAttachmentRef>>> ingestBatch({
    required String contextId,
    required List<InlineImageInput> inputs,
  }) async {
    if (inputs.isEmpty) {
      return const SyscallResult<List<ImageAttachmentRef>>.success(
        <ImageAttachmentRef>[],
      );
    }

    // 1. Per-turn image count limit.
    if (inputs.length > maxImagesPerTurn) {
      return const SyscallResult<List<ImageAttachmentRef>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'TOO_MANY_IMAGES',
          message: 'At most 4 images may be attached per turn.',
          recoverable: false,
        ),
      );
    }

    final stagedItems = <MediaBlobWriteItem>[];
    var totalCleanChars = 0;
    var totalEstimatedDecodedBytes = 0;
    var totalDecodedBytes = 0;

    for (var i = 0; i < inputs.length; i++) {
      final input = inputs[i];

      // 2. Reject any uri field (including empty string).
      if (input.uri != null) {
        return const SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'IMAGE_URI_NOT_SUPPORTED',
            message:
                'External or file image URIs are not supported; pass inline base64 data.',
            recoverable: false,
          ),
        );
      }

      // 3. Declared MIME whitelist check.
      final rawMime = input.mimeType;
      if (rawMime is! String) {
        return const SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_IMAGE_FORMAT',
            message: 'Image mimeType must be a string (image/png, image/jpeg, or image/webp).',
            recoverable: false,
          ),
        );
      }
      final normalizedMime = rawMime.trim().toLowerCase();
      if (!ImageAttachmentRef.allowedMimeTypes.contains(normalizedMime)) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_IMAGE_FORMAT',
            message: 'Unsupported image MIME type "$normalizedMime".',
            recoverable: false,
          ),
        );
      }

      // 4. Reject non-string data or `data:` URL prefix.
      final rawData = input.data;
      if (rawData is! String) {
        return const SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_IMAGE_BASE64',
            message: 'Image data must be a base64 string.',
            recoverable: false,
          ),
        );
      }
      if (_startsWithDataPrefix(rawData)) {
        return const SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_IMAGE_BASE64',
            message:
                'Do not include a data:...;base64, prefix; pass raw base64.',
            recoverable: false,
          ),
        );
      }

      // 5. Pre-base64Decode OOM character length & standard Base64 charset guard.
      if (rawData.length > maxRawBase64CharsPerImage) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'IMAGE_TOO_LARGE',
            message:
                'Image #${i + 1} raw base64 length (${rawData.length} chars) exceeds limit ($maxRawBase64CharsPerImage chars).',
            recoverable: false,
          ),
        );
      }

      final cleanRes = _scanAndCleanBase64(
        rawData,
        imageIndex: i,
        priorTotalCleanChars: totalCleanChars,
        priorTotalEstimatedBytes: totalEstimatedDecodedBytes,
      );
      if (!cleanRes.ok) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(cleanRes.error!);
      }
      final scanned = cleanRes.value!;
      final cleanBase64 = scanned.cleanBase64;
      totalCleanChars += cleanBase64.length;
      totalEstimatedDecodedBytes += scanned.estimatedDecodedBytes;

      // 6. Decode and enforce exact decoded byte limits.
      final Uint8List decoded;
      try {
        decoded = base64Decode(cleanBase64);
      } on FormatException {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_IMAGE_BASE64',
            message: 'Image #${i + 1} contains invalid base64 encoding.',
            recoverable: false,
          ),
        );
      }

      if (decoded.isEmpty) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_IMAGE_BASE64',
            message: 'Image #${i + 1} decoded to 0 bytes.',
            recoverable: false,
          ),
        );
      }
      if (decoded.length > maxDecodedBytesPerImage) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'IMAGE_TOO_LARGE',
            message:
                'Image #${i + 1} size (${decoded.length} bytes) exceeds 5 MiB limit ($maxDecodedBytesPerImage bytes).',
            recoverable: false,
          ),
        );
      }
      totalDecodedBytes += decoded.length;
      if (totalDecodedBytes > maxTotalDecodedBytesPerTurn) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'TURN_IMAGE_BYTES_EXCEEDED',
            message:
                'Total attached image bytes ($totalDecodedBytes bytes) exceed 12 MiB per-turn limit ($maxTotalDecodedBytesPerTurn bytes).',
            recoverable: false,
          ),
        );
      }

      // 7. Container signature, dimensions, aspect ratio, and lossless EXIF/metadata stripping.
      final sanitizedRes = PureDartImageSanitizer.validateAndStrip(
        bytes: decoded,
        declaredMimeType: normalizedMime,
      );
      if (!sanitizedRes.ok) {
        return SyscallResult<List<ImageAttachmentRef>>.failure(
          sanitizedRes.error!,
        );
      }
      final sanitized = sanitizedRes.value!;

      // Compute content-addressed SHA-256 and mediaId on stripped bytes; redact caption only.
      final digestHex = sha256.convert(sanitized.strippedBytes).toString();
      final mediaId = ImageAttachmentRef.deriveMediaIdFromSha256(digestHex);
      final rawCaption = input.caption;
      final redactedCaption =
          (rawCaption == null || rawCaption.trim().isEmpty)
              ? null
              : redactor.redactString(rawCaption);

      final ref = ImageAttachmentRef(
        mediaId: mediaId,
        sha256: digestHex,
        mimeType: sanitized.mimeType,
        byteLength: sanitized.strippedBytes.length,
        width: sanitized.width,
        height: sanitized.height,
        sourceKind: input.sourceKind,
        caption: redactedCaption,
        metadataStripped: sanitized.metadataStripped,
        exifOrientation: sanitized.exifOrientation,
      );
      stagedItems.add(
        MediaBlobWriteItem(
          ref: ref,
          strippedBytes: sanitized.strippedBytes,
        ),
      );
    }

    // 8. Atomic batch persistence only after all items pass validation.
    return blobStore.putBlobsBatch(
      contextId: contextId,
      items: stagedItems,
    );
  }

  static bool _startsWithDataPrefix(String raw) {
    var start = 0;
    while (start < raw.length) {
      final c = raw.codeUnitAt(start);
      if (c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A) {
        start += 1;
      } else {
        break;
      }
    }
    if (raw.length - start < 5) {
      return false;
    }
    final prefix = raw.substring(start, start + 5).toLowerCase();
    return prefix == 'data:';
  }

  static SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>
      _scanAndCleanBase64(
    String rawData, {
    required int imageIndex,
    required int priorTotalCleanChars,
    required int priorTotalEstimatedBytes,
  }) {
    // Allow up to 12 extra chars (3 padding-rounded blocks across up to 4 images) during the
    // streaming character scan so exact 12 MiB split across 3x4 MiB images is not falsely
    // rejected before exact pre-decode byte accounting below.
    const maxTurnCleanCharsWithPaddingSlack =
        maxTotalCleanBase64CharsPerTurn + 12;

    final codeUnits = <int>[];
    var cleanCount = 0;
    var paddingCount = 0;

    for (var idx = 0; idx < rawData.length; idx++) {
      final c = rawData.codeUnitAt(idx);
      // Skip ASCII whitespace only.
      if (c == 0x20 || c == 0x09 || c == 0x0D || c == 0x0A) {
        continue;
      }

      if (c == 0x3D) {
        // '=' padding
        paddingCount += 1;
        if (paddingCount > 2) {
          return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_IMAGE_BASE64',
              message: 'Image #${imageIndex + 1} has invalid base64 padding.',
              recoverable: false,
            ),
          );
        }
      } else {
        if (paddingCount > 0) {
          return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_IMAGE_BASE64',
              message:
                  'Image #${imageIndex + 1} has base64 data after padding.',
              recoverable: false,
            ),
          );
        }
        final isAlphaUpper = c >= 0x41 && c <= 0x5A;
        final isAlphaLower = c >= 0x61 && c <= 0x7A;
        final isDigit = c >= 0x30 && c <= 0x39;
        final isPlusOrSlash = c == 0x2B || c == 0x2F;
        if (!isAlphaUpper && !isAlphaLower && !isDigit && !isPlusOrSlash) {
          return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_IMAGE_BASE64',
              message:
                  'Image #${imageIndex + 1} contains non-base64 characters.',
              recoverable: false,
            ),
          );
        }
      }

      cleanCount += 1;
      if (cleanCount > maxCleanBase64CharsPerImage) {
        return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'IMAGE_TOO_LARGE',
            message:
                'Image #${imageIndex + 1} base64 length exceeds 5 MiB encoded limit ($maxCleanBase64CharsPerImage chars).',
            recoverable: false,
          ),
        );
      }
      if (priorTotalCleanChars + cleanCount > maxTurnCleanCharsWithPaddingSlack) {
        return const SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'TURN_IMAGE_BYTES_EXCEEDED',
            message:
                'Total attached image base64 length exceeds 12 MiB per-turn encoded limit ($maxTotalCleanBase64CharsPerTurn chars).',
            recoverable: false,
          ),
        );
      }

      codeUnits.add(c);
    }

    if (cleanCount == 0 || cleanCount % 4 != 0) {
      return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_IMAGE_BASE64',
          message:
              'Image #${imageIndex + 1} base64 length ($cleanCount) must be a positive multiple of 4.',
          recoverable: false,
        ),
      );
    }

    final estimatedDecodedBytes = ((cleanCount ~/ 4) * 3) - paddingCount;
    if (estimatedDecodedBytes > maxDecodedBytesPerImage) {
      return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IMAGE_TOO_LARGE',
          message:
              'Image #${imageIndex + 1} size ($estimatedDecodedBytes bytes) exceeds 5 MiB limit ($maxDecodedBytesPerImage bytes).',
          recoverable: false,
        ),
      );
    }
    if (priorTotalEstimatedBytes + estimatedDecodedBytes >
        maxTotalDecodedBytesPerTurn) {
      return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'TURN_IMAGE_BYTES_EXCEEDED',
          message:
              'Total attached image bytes (${priorTotalEstimatedBytes + estimatedDecodedBytes} bytes) exceed 12 MiB per-turn limit ($maxTotalDecodedBytesPerTurn bytes).',
          recoverable: false,
        ),
      );
    }

    return SyscallResult<({String cleanBase64, int estimatedDecodedBytes})>.success(
      (
        cleanBase64: String.fromCharCodes(codeUnits),
        estimatedDecodedBytes: estimatedDecodedBytes,
      ),
    );
  }
}
