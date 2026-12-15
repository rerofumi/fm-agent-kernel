import 'dart:math' as math;
import 'dart:typed_data';

import 'package:agent_kernel/agent_kernel.dart';

/// Result of pure-Dart container validation and lossless metadata stripping ([D-1704]).
final class SanitizedImageResult {
  const SanitizedImageResult({
    required this.mimeType,
    required this.width,
    required this.height,
    required this.strippedBytes,
    this.exifOrientation,
    this.metadataStripped = true,
  });

  final String mimeType;
  final int width;
  final int height;
  final Uint8List strippedBytes;

  /// Original EXIF `Orientation` (`2..8`) extracted prior to stripping, or `null` when `1`/absent.
  final int? exifOrientation;
  final bool metadataStripped;
}

/// Pure-Dart image container validator, lossless EXIF/metadata stripper, and EXIF Orientation parser ([D-1704]).
///
/// Supports `image/png` (W3C PNG 3rd Ed.), `image/jpeg` (ITU-T T.81), and `image/webp` (RFC 9649 / RFC 6386)
/// with zero external Pub dependencies or native FFI.
final class PureDartImageSanitizer {
  const PureDartImageSanitizer._();

  static const int maxWidth = 4096;
  static const int maxHeight = 4096;
  static const int maxPixels = 16777216; // 16 MP
  static const int maxAspectRatio = 20; // 20:1

  static const int maxPngChunks = 16384;
  static const int maxJpegSegments = 4096;
  static const int maxWebpChunks = 4096;

  static const List<int> _pngSignature = <int>[
    0x89,
    0x50,
    0x4E,
    0x47,
    0x0D,
    0x0A,
    0x1A,
    0x0A,
  ];

  static final Uint32List _crc32Table = _buildCrc32Table();

  static Uint32List _buildCrc32Table() {
    final table = Uint32List(256);
    for (var n = 0; n < 256; n++) {
      var c = n;
      for (var k = 0; k < 8; k++) {
        if ((c & 1) != 0) {
          c = 0xEDB88320 ^ (c >>> 1);
        } else {
          c = c >>> 1;
        }
      }
      table[n] = c;
    }
    return table;
  }

  /// Computes IEEE 802.3 CRC-32 over [bytes] slice `[offset .. offset + length)`.
  static int computeCrc32(Uint8List bytes, int offset, int length) {
    var c = 0xFFFFFFFF;
    final end = offset + length;
    for (var i = offset; i < end; i++) {
      c = _crc32Table[(c ^ bytes[i]) & 0xFF] ^ (c >>> 8);
    }
    return (c ^ 0xFFFFFFFF) & 0xFFFFFFFF;
  }

  /// Validates container structure, matches [declaredMimeType] against actual magic bytes,
  /// enforces dimension/pixel/aspect-ratio limits, extracts EXIF `Orientation`, and strips
  /// EXIF/XMP/text/comment metadata losslessly.
  static SyscallResult<SanitizedImageResult> validateAndStrip({
    required Uint8List bytes,
    required String declaredMimeType,
  }) {
    if (!ImageAttachmentRef.allowedMimeTypes.contains(declaredMimeType)) {
      return SyscallResult<SanitizedImageResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_IMAGE_FORMAT',
          message: 'Unsupported declared image MIME type "$declaredMimeType".',
          recoverable: false,
        ),
      );
    }

    final detectedMime = detectMimeType(bytes);
    if (detectedMime == null || detectedMime != declaredMimeType) {
      return SyscallResult<SanitizedImageResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_IMAGE_FORMAT',
          message:
              'Image container signature does not match declared MIME type "$declaredMimeType".',
          recoverable: false,
        ),
      );
    }

    return switch (declaredMimeType) {
      'image/png' => _sanitizePng(bytes),
      'image/jpeg' => _sanitizeJpeg(bytes),
      'image/webp' => _sanitizeWebp(bytes),
      _ => const SyscallResult<SanitizedImageResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_IMAGE_FORMAT',
            message: 'Unsupported image format.',
            recoverable: false,
          ),
        ),
    };
  }

  /// Detects actual container MIME type from leading magic bytes (`png` / `jpeg` / `webp`), or `null`.
  static String? detectMimeType(Uint8List bytes) {
    if (bytes.length >= 8 && _matchesBytes(bytes, 0, _pngSignature)) {
      return 'image/png';
    }
    if (bytes.length >= 3 &&
        bytes[0] == 0xFF &&
        bytes[1] == 0xD8 &&
        bytes[2] == 0xFF) {
      return 'image/jpeg';
    }
    if (bytes.length >= 12 &&
        bytes[0] == 0x52 && // R
        bytes[1] == 0x49 && // I
        bytes[2] == 0x46 && // F
        bytes[3] == 0x46 && // F
        bytes[8] == 0x57 && // W
        bytes[9] == 0x45 && // E
        bytes[10] == 0x42 && // B
        bytes[11] == 0x50) {
      // P
      return 'image/webp';
    }
    return null;
  }

  /// Common EXIF TIFF `Orientation` (`0x0112`) parser for JPEG `APP1`, PNG `eXIf`, and WebP `EXIF` ([D-1704] §3.4).
  ///
  /// Returns `2..8` when a non-normal orientation is found, or `null` for `1`, absent, or malformed EXIF.
  /// Never throws on corrupted internal EXIF offsets.
  static int? tryParseExifOrientation(Uint8List exifChunkPayload) {
    try {
      var tiffStart = 0;
      if (exifChunkPayload.length >= 6 &&
          exifChunkPayload[0] == 0x45 && // E
          exifChunkPayload[1] == 0x78 && // x
          exifChunkPayload[2] == 0x69 && // i
          exifChunkPayload[3] == 0x66 && // f
          exifChunkPayload[4] == 0x00 &&
          exifChunkPayload[5] == 0x00) {
        tiffStart = 6;
      }
      if (exifChunkPayload.length - tiffStart < 8) {
        return null;
      }

      final b0 = exifChunkPayload[tiffStart];
      final b1 = exifChunkPayload[tiffStart + 1];
      final Endian endian;
      if (b0 == 0x49 && b1 == 0x49) {
        endian = Endian.little; // "II"
      } else if (b0 == 0x4D && b1 == 0x4D) {
        endian = Endian.big; // "MM"
      } else {
        return null;
      }

      final bd = ByteData.sublistView(exifChunkPayload);
      final magic = bd.getUint16(tiffStart + 2, endian);
      if (magic != 0x002A) {
        return null;
      }

      final ifd0Offset = bd.getUint32(tiffStart + 4, endian);
      if (ifd0Offset < 8) {
        return null;
      }
      final ifd0Pos = tiffStart + ifd0Offset;
      if (ifd0Pos + 2 > exifChunkPayload.length) {
        return null;
      }

      final entryCount = math.min(bd.getUint16(ifd0Pos, endian), 512);
      for (var i = 0; i < entryCount; i++) {
        final entryPos = ifd0Pos + 2 + i * 12;
        if (entryPos + 12 > exifChunkPayload.length) {
          break;
        }
        final tag = bd.getUint16(entryPos, endian);
        if (tag != 0x0112) {
          continue;
        }
        final fieldType = bd.getUint16(entryPos + 2, endian);
        final count = bd.getUint32(entryPos + 4, endian);
        if (count != 1) {
          return null;
        }
        int? val;
        if (fieldType == 3) {
          // SHORT (2B) left-aligned in the 4-byte value/offset field for both II and MM.
          val = bd.getUint16(entryPos + 8, endian);
        } else if (fieldType == 4) {
          // Non-standard LONG (4B) fallback.
          val = bd.getUint32(entryPos + 8, endian);
        } else {
          return null;
        }
        if (val >= 2 && val <= 8) {
          return val;
        }
        return null;
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  static SyscallResult<void> _validateDimensions(int width, int height) {
    if (width < 1 ||
        height < 1 ||
        width > maxWidth ||
        height > maxHeight ||
        width * height > maxPixels ||
        width > height * maxAspectRatio ||
        height > width * maxAspectRatio) {
      return SyscallResult<void>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IMAGE_DIMENSIONS_EXCEEDED',
          message:
              'Image dimensions ${width}x$height exceed allowed limits '
              '(1..$maxWidth px, <= $maxPixels pixels, aspect ratio <= $maxAspectRatio:1).',
          recoverable: false,
        ),
      );
    }
    return const SyscallResult<void>.success(null);
  }

  static SyscallResult<SanitizedImageResult> _sanitizePng(Uint8List bytes) {
    if (bytes.length < 33 || !_matchesBytes(bytes, 0, _pngSignature)) {
      return _invalidFormat('Invalid PNG signature or truncated header.');
    }

    final bd = ByteData.sublistView(bytes);
    final out = BytesBuilder(copy: false);
    out.add(_pngSignature);

    var offset = 8;
    var chunkCount = 0;
    var hasIdat = false;
    var seenIend = false;
    int? width;
    int? height;
    int? exifOrientation;

    while (offset < bytes.length) {
      if (chunkCount >= maxPngChunks) {
        return _invalidFormat('PNG exceeds maximum chunk count ($maxPngChunks).');
      }
      if (offset + 12 > bytes.length) {
        return _invalidFormat('Truncated PNG chunk header.');
      }

      final length = bd.getUint32(offset, Endian.big);
      if (length > 0x7FFFFFFF || offset + 12 + length > bytes.length) {
        return _invalidFormat('Invalid PNG chunk length.');
      }

      for (var i = 0; i < 4; i++) {
        final b = bytes[offset + 4 + i];
        final isAlpha = (b >= 0x41 && b <= 0x5A) || (b >= 0x61 && b <= 0x7A);
        if (!isAlpha) {
          return _invalidFormat('Invalid non-ASCII PNG chunk type.');
        }
      }

      final type = String.fromCharCodes(bytes, offset + 4, offset + 8);
      final recordedCrc = bd.getUint32(offset + 8 + length, Endian.big);
      final computedCrc = computeCrc32(bytes, offset + 4, 4 + length);
      if (recordedCrc != computedCrc) {
        return _invalidFormat('PNG chunk "$type" CRC-32 mismatch.');
      }

      if (chunkCount == 0) {
        if (type != 'IHDR' || length != 13) {
          return _invalidFormat('PNG must begin with a 13-byte IHDR chunk.');
        }
        width = bd.getUint32(offset + 8, Endian.big);
        height = bd.getUint32(offset + 12, Endian.big);
      }

      if (type == 'acTL' || type == 'fcTL' || type == 'fdAT') {
        return _invalidFormat('Animated PNG (APNG) is not supported.');
      }

      if (type == 'IDAT') {
        hasIdat = true;
      }

      final chunkEnd = offset + 12 + length;
      if (type == 'eXIf') {
        exifOrientation ??= tryParseExifOrientation(
          Uint8List.sublistView(bytes, offset + 8, offset + 8 + length),
        );
      } else if (type == 'tEXt' || type == 'zTXt' || type == 'iTXt') {
        // Losslessly strip text/XMP metadata chunks.
      } else {
        out.add(Uint8List.sublistView(bytes, offset, chunkEnd));
      }

      if (type == 'IEND') {
        if (length != 0) {
          return _invalidFormat('PNG IEND chunk must have length 0.');
        }
        if (!hasIdat) {
          return _invalidFormat('PNG contains no IDAT image data.');
        }
        if (chunkEnd != bytes.length) {
          return _invalidFormat('Trailing data found after PNG IEND chunk.');
        }
        seenIend = true;
        offset = chunkEnd;
        break;
      }

      offset = chunkEnd;
      chunkCount += 1;
    }

    if (!seenIend || width == null || height == null) {
      return _invalidFormat('Incomplete PNG stream (missing IHDR or IEND).');
    }

    final dimCheck = _validateDimensions(width, height);
    if (!dimCheck.ok) {
      return SyscallResult<SanitizedImageResult>.failure(dimCheck.error!);
    }

    return SyscallResult<SanitizedImageResult>.success(
      SanitizedImageResult(
        mimeType: 'image/png',
        width: width,
        height: height,
        strippedBytes: out.takeBytes(),
        exifOrientation: exifOrientation,
        metadataStripped: true,
      ),
    );
  }

  static SyscallResult<SanitizedImageResult> _sanitizeJpeg(Uint8List bytes) {
    if (bytes.length < 4 ||
        bytes[0] != 0xFF ||
        bytes[1] != 0xD8 ||
        bytes[2] != 0xFF) {
      return _invalidFormat('Invalid JPEG signature.');
    }

    final out = BytesBuilder(copy: false);
    out.add(const <int>[0xFF, 0xD8]);

    var pos = 2;
    var segments = 0;
    int? width;
    int? height;
    int? exifOrientation;
    var seenSos = false;

    while (pos < bytes.length) {
      segments += 1;
      if (segments > maxJpegSegments) {
        return _invalidFormat(
          'JPEG exceeds maximum marker segment count ($maxJpegSegments).',
        );
      }
      if (bytes[pos] != 0xFF) {
        return _invalidFormat('Expected JPEG 0xFF marker prefix.');
      }
      while (pos < bytes.length && bytes[pos] == 0xFF) {
        pos += 1;
      }
      if (pos >= bytes.length) {
        return _invalidFormat('Truncated JPEG marker.');
      }
      final marker = bytes[pos++];
      if (marker == 0x00) {
        return _invalidFormat('Invalid 0xFF00 byte stuffing in JPEG header.');
      }

      // Standalone markers without length field.
      if (marker == 0xD8) {
        return _invalidFormat('Unexpected duplicate SOI marker in JPEG.');
      }
      if (marker == 0xD9) {
        return _invalidFormat('Unexpected EOI marker before SOS in JPEG.');
      }
      if (marker == 0x01 || (marker >= 0xD0 && marker <= 0xD7)) {
        out.add(<int>[0xFF, marker]);
        continue;
      }

      if (pos + 2 > bytes.length) {
        return _invalidFormat('Truncated JPEG segment length.');
      }
      final segLen = (bytes[pos] << 8) | bytes[pos + 1];
      if (segLen < 2 || pos + segLen > bytes.length) {
        return _invalidFormat('Invalid JPEG segment length.');
      }
      final payloadStart = pos + 2;
      final payloadLen = segLen - 2;

      // Valid SOFn markers: 0xC0..0xCF excluding 0xC4 (DHT), 0xC8 (JPG), 0xCC (DAC).
      final isSof = marker >= 0xC0 &&
          marker <= 0xCF &&
          marker != 0xC4 &&
          marker != 0xC8 &&
          marker != 0xCC;
      if (isSof) {
        if (segLen < 8) {
          return _invalidFormat('Truncated JPEG SOFn segment.');
        }
        height = (bytes[payloadStart + 1] << 8) | bytes[payloadStart + 2];
        width = (bytes[payloadStart + 3] << 8) | bytes[payloadStart + 4];
        out.add(<int>[0xFF, marker]);
        out.add(Uint8List.sublistView(bytes, pos, pos + segLen));
        pos += segLen;
        continue;
      }

      if (marker == 0xE1) {
        // APP1: extract EXIF orientation if present, then strip all APP1 (EXIF & XMP).
        if (payloadLen >= 6 &&
            bytes[payloadStart] == 0x45 &&
            bytes[payloadStart + 1] == 0x78 &&
            bytes[payloadStart + 2] == 0x69 &&
            bytes[payloadStart + 3] == 0x66 &&
            bytes[payloadStart + 4] == 0x00 &&
            bytes[payloadStart + 5] == 0x00) {
          exifOrientation ??= tryParseExifOrientation(
            Uint8List.sublistView(bytes, payloadStart, payloadStart + payloadLen),
          );
        }
        pos += segLen;
        continue;
      }

      if (marker == 0xFE) {
        // COM: strip all comment segments.
        pos += segLen;
        continue;
      }

      if (marker == 0xDA) {
        // SOS: require valid SOFn dimensions and trailing EOI (0xFF 0xD9), then copy rest verbatim.
        if (width == null || height == null) {
          return _invalidFormat('JPEG SOS encountered before any valid SOFn.');
        }
        if (!_hasTrailingJpegEoi(bytes, pos + segLen)) {
          return _invalidFormat('Truncated JPEG stream (missing EOI marker).');
        }
        out.add(<int>[0xFF, marker]);
        out.add(Uint8List.sublistView(bytes, pos, bytes.length));
        seenSos = true;
        break;
      }

      // Preserve APP0, APP2 (ICC), APP14 (Adobe), DQT, DHT, DRI, and other non-metadata segments.
      out.add(<int>[0xFF, marker]);
      out.add(Uint8List.sublistView(bytes, pos, pos + segLen));
      pos += segLen;
    }

    if (!seenSos || width == null || height == null) {
      return _invalidFormat('Incomplete JPEG stream (missing SOFn or SOS).');
    }

    final dimCheck = _validateDimensions(width, height);
    if (!dimCheck.ok) {
      return SyscallResult<SanitizedImageResult>.failure(dimCheck.error!);
    }

    return SyscallResult<SanitizedImageResult>.success(
      SanitizedImageResult(
        mimeType: 'image/jpeg',
        width: width,
        height: height,
        strippedBytes: out.takeBytes(),
        exifOrientation: exifOrientation,
        metadataStripped: true,
      ),
    );
  }

  static bool _hasTrailingJpegEoi(Uint8List bytes, int scanDataStart) {
    if (bytes.length < scanDataStart + 2) {
      return false;
    }
    for (var i = bytes.length - 2; i >= scanDataStart; i--) {
      if (bytes[i] == 0xFF && bytes[i + 1] == 0xD9) {
        return true;
      }
    }
    return false;
  }

  static SyscallResult<SanitizedImageResult> _sanitizeWebp(Uint8List bytes) {
    if (bytes.length < 20) {
      return _invalidFormat('Truncated WebP RIFF container.');
    }
    final bd = ByteData.sublistView(bytes);
    final riffSize = bd.getUint32(4, Endian.little);
    if (riffSize < 12 || (riffSize & 1) != 0 || 8 + riffSize != bytes.length) {
      return _invalidFormat('Invalid WebP RIFF size or trailing data.');
    }

    final keptChunks = <({String fourCC, Uint8List payload})>[];
    var pos = 12;
    var chunkIndex = 0;
    int? canvasWidth;
    int? canvasHeight;
    int? bitstreamWidth;
    int? bitstreamHeight;
    int? exifOrientation;

    while (pos < bytes.length) {
      if (chunkIndex >= maxWebpChunks) {
        return _invalidFormat(
          'WebP exceeds maximum chunk count ($maxWebpChunks).',
        );
      }
      if (pos + 8 > bytes.length) {
        return _invalidFormat('Truncated WebP chunk header.');
      }

      final fourCC = String.fromCharCodes(bytes, pos, pos + 4);
      final chunkSize = bd.getUint32(pos + 4, Endian.little);
      final pad = chunkSize & 1;
      if (chunkSize > 0x7FFFFFFF || pos + 8 + chunkSize + pad > bytes.length) {
        return _invalidFormat('Invalid WebP chunk size for "$fourCC".');
      }

      final payload = Uint8List.sublistView(bytes, pos + 8, pos + 8 + chunkSize);

      if (fourCC == 'ANIM' || fourCC == 'ANMF') {
        return _invalidFormat('Animated WebP is not supported.');
      }

      if (fourCC == 'VP8X') {
        if (chunkIndex != 0 || chunkSize != 10) {
          return _invalidFormat(
            'WebP VP8X chunk must be the first chunk with length 10.',
          );
        }
        final flags = payload[0];
        if ((flags & 0x02) != 0) {
          return _invalidFormat('Animated WebP (VP8X ANIMATION_FLAG) is not supported.');
        }
        canvasWidth = 1 + (payload[4] | (payload[5] << 8) | (payload[6] << 16));
        canvasHeight = 1 + (payload[7] | (payload[8] << 8) | (payload[9] << 16));

        // Copy payload and clear EXIF_FLAG (0x08) and XMP_FLAG (0x04).
        final patchedPayload = Uint8List.fromList(payload);
        patchedPayload[0] = patchedPayload[0] & ~0x0C;
        keptChunks.add((fourCC: fourCC, payload: patchedPayload));
      } else if (fourCC == 'VP8 ') {
        if (chunkSize < 10) {
          return _invalidFormat('Truncated WebP VP8 chunk.');
        }
        if ((payload[0] & 0x01) != 0) {
          return _invalidFormat('WebP VP8 frame is not a keyframe.');
        }
        if (payload[3] != 0x9D || payload[4] != 0x01 || payload[5] != 0x2A) {
          return _invalidFormat('Invalid WebP VP8 start code.');
        }
        bitstreamWidth = (payload[6] | (payload[7] << 8)) & 0x3FFF;
        bitstreamHeight = (payload[8] | (payload[9] << 8)) & 0x3FFF;
        keptChunks.add((fourCC: fourCC, payload: payload));
      } else if (fourCC == 'VP8L') {
        if (chunkSize < 5 || payload[0] != 0x2F) {
          return _invalidFormat('Invalid WebP VP8L header.');
        }
        final bits = payload[1] |
            (payload[2] << 8) |
            (payload[3] << 16) |
            (payload[4] << 24);
        final version = (bits >>> 29) & 0x07;
        if (version != 0) {
          return _invalidFormat('Unsupported WebP VP8L version ($version).');
        }
        bitstreamWidth = (bits & 0x3FFF) + 1;
        bitstreamHeight = ((bits >>> 14) & 0x3FFF) + 1;
        keptChunks.add((fourCC: fourCC, payload: payload));
      } else if (fourCC == 'EXIF') {
        exifOrientation ??= tryParseExifOrientation(payload);
        // Strip EXIF chunk and its trailing odd-length pad byte.
      } else if (fourCC == 'XMP ') {
        // Strip XMP chunk and its trailing odd-length pad byte.
      } else {
        keptChunks.add((fourCC: fourCC, payload: payload));
      }

      pos += 8 + chunkSize + pad;
      chunkIndex += 1;
    }

    if (pos != bytes.length) {
      return _invalidFormat('WebP chunks did not align with RIFF container end.');
    }
    if (bitstreamWidth == null || bitstreamHeight == null) {
      return _invalidFormat('WebP contains no VP8 or VP8L image bitstream chunk.');
    }

    final bsDimCheck = _validateDimensions(bitstreamWidth, bitstreamHeight);
    if (!bsDimCheck.ok) {
      return SyscallResult<SanitizedImageResult>.failure(bsDimCheck.error!);
    }

    final int finalWidth;
    final int finalHeight;
    if (canvasWidth != null && canvasHeight != null) {
      final canvasDimCheck = _validateDimensions(canvasWidth, canvasHeight);
      if (!canvasDimCheck.ok) {
        return SyscallResult<SanitizedImageResult>.failure(canvasDimCheck.error!);
      }
      if (bitstreamWidth > canvasWidth || bitstreamHeight > canvasHeight) {
        return SyscallResult<SanitizedImageResult>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'IMAGE_DIMENSIONS_EXCEEDED',
            message:
                'WebP bitstream dimensions ${bitstreamWidth}x$bitstreamHeight '
                'exceed VP8X canvas ${canvasWidth}x$canvasHeight.',
            recoverable: false,
          ),
        );
      }
      finalWidth = canvasWidth;
      finalHeight = canvasHeight;
    } else {
      finalWidth = bitstreamWidth;
      finalHeight = bitstreamHeight;
    }

    // Rebuild RIFF container with preserved chunks, odd-length 0x00 padding, and recalculated riffSize.
    final out = BytesBuilder(copy: false);
    out.add(const <int>[0x52, 0x49, 0x46, 0x46]); // RIFF
    out.add(const <int>[0x00, 0x00, 0x00, 0x00]); // riffSize placeholder
    out.add(const <int>[0x57, 0x45, 0x42, 0x50]); // WEBP

    final sizeBuf = Uint8List(4);
    final sizeBd = ByteData.sublistView(sizeBuf);
    for (final chunk in keptChunks) {
      out.add(chunk.fourCC.codeUnits);
      sizeBd.setUint32(0, chunk.payload.length, Endian.little);
      out.add(Uint8List.fromList(sizeBuf));
      out.add(chunk.payload);
      if ((chunk.payload.length & 1) == 1) {
        out.addByte(0x00);
      }
    }

    final resultBytes = out.takeBytes();
    ByteData.sublistView(resultBytes).setUint32(
      4,
      resultBytes.length - 8,
      Endian.little,
    );

    return SyscallResult<SanitizedImageResult>.success(
      SanitizedImageResult(
        mimeType: 'image/webp',
        width: finalWidth,
        height: finalHeight,
        strippedBytes: resultBytes,
        exifOrientation: exifOrientation,
        metadataStripped: true,
      ),
    );
  }

  static bool _matchesBytes(Uint8List bytes, int offset, List<int> expected) {
    if (offset + expected.length > bytes.length) {
      return false;
    }
    for (var i = 0; i < expected.length; i++) {
      if (bytes[offset + i] != expected[i]) {
        return false;
      }
    }
    return true;
  }

  static SyscallResult<SanitizedImageResult> _invalidFormat(String message) {
    return SyscallResult<SanitizedImageResult>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_IMAGE_FORMAT',
        message: message,
        recoverable: false,
      ),
    );
  }
}
