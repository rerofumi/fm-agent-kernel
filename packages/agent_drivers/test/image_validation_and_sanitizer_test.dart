import 'dart:convert';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

/// Builds a valid PNG chunk `[Length:4B][Type:4B][Data][CRC32:4B]`.
Uint8List _pngChunk(String type, List<int> data) {
  final buf = Uint8List(12 + data.length);
  final bd = ByteData.sublistView(buf);
  bd.setUint32(0, data.length, Endian.big);
  for (var i = 0; i < 4; i++) {
    buf[4 + i] = type.codeUnitAt(i);
  }
  buf.setRange(8, 8 + data.length, data);
  final crc = PureDartImageSanitizer.computeCrc32(buf, 4, 4 + data.length);
  bd.setUint32(8 + data.length, crc, Endian.big);
  return buf;
}

/// Builds a synthetic valid PNG container with configurable dimensions and optional extra chunks.
Uint8List _buildPng({
  required int width,
  required int height,
  List<Uint8List> extraChunksBeforeIdat = const <Uint8List>[],
  List<int> idatPayload = const <int>[0x78, 0x9C, 0x63, 0x00, 0x00, 0x00, 0x02, 0x00, 0x01],
  List<int> trailingGarbage = const <int>[],
}) {
  final ihdrData = Uint8List(13);
  final bd = ByteData.sublistView(ihdrData);
  bd.setUint32(0, width, Endian.big);
  bd.setUint32(4, height, Endian.big);
  ihdrData[8] = 8; // bit depth
  ihdrData[9] = 2; // RGB
  final builder = BytesBuilder(copy: false)
    ..add(const <int>[0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])
    ..add(_pngChunk('IHDR', ihdrData));
  for (final extra in extraChunksBeforeIdat) {
    builder.add(extra);
  }
  builder
    ..add(_pngChunk('IDAT', idatPayload))
    ..add(_pngChunk('IEND', const <int>[]))
    ..add(trailingGarbage);
  return builder.takeBytes();
}

/// Builds a minimal TIFF EXIF payload with Orientation tag `0x0112` in Little-Endian (`II`) or Big-Endian (`MM`).
Uint8List _buildExifTiff({
  required int orientation,
  required Endian endian,
  bool includeExifPrefix = false,
  String? secretNote,
}) {
  final prefix = includeExifPrefix
      ? const <int>[0x45, 0x78, 0x69, 0x66, 0x00, 0x00]
      : const <int>[];
  final extra = secretNote == null ? const <int>[] : utf8.encode(secretNote);
  // TIFF header (8) + IFD0 count (2) + 1 entry (12) + nextIFD (4) = 26 bytes
  final tiff = Uint8List(26 + extra.length);
  final bd = ByteData.sublistView(tiff);
  if (endian == Endian.little) {
    tiff[0] = 0x49;
    tiff[1] = 0x49;
  } else {
    tiff[0] = 0x4D;
    tiff[1] = 0x4D;
  }
  bd.setUint16(2, 0x002A, endian);
  bd.setUint32(4, 8, endian); // IFD0 at offset 8
  bd.setUint16(8, 1, endian); // 1 entry
  bd.setUint16(10, 0x0112, endian); // Orientation tag
  bd.setUint16(12, 3, endian); // SHORT
  bd.setUint32(14, 1, endian); // count = 1
  bd.setUint16(18, orientation, endian); // left-aligned SHORT in 4-byte value field
  bd.setUint32(22, 0, endian); // next IFD = 0
  if (extra.isNotEmpty) {
    tiff.setRange(26, 26 + extra.length, extra);
  }
  return Uint8List.fromList(<int>[...prefix, ...tiff]);
}

Uint8List _jpegSegment(int marker, List<int> payload) {
  final segLen = payload.length + 2;
  return Uint8List.fromList(<int>[
    0xFF,
    marker,
    (segLen >> 8) & 0xFF,
    segLen & 0xFF,
    ...payload,
  ]);
}

/// Builds a synthetic valid JPEG with DHT (0xFFC4) before SOF0, optional APP1/COM/APP2/APP14, and scan data + EOI.
Uint8List _buildJpeg({
  required int width,
  required int height,
  List<Uint8List> extraSegmentsBeforeSof = const <Uint8List>[],
  List<Uint8List> extraSegmentsAfterSof = const <Uint8List>[],
  List<int> scanBytes = const <int>[0x11, 0x22, 0x33, 0x44, 0xFF, 0x00, 0x55],
  bool includeEoi = true,
}) {
  // Fake DHT (0xFFC4) containing misleading bytes at height/width offsets (0x20, 0x00 = 8192)
  final dhtPayload = <int>[0x00, 0x20, 0x00, 0x20, 0x00, 0x01, 0x02, 0x03];
  // SOF0 (0xFFC0): precision=8, height (BE), width (BE), numComponents=3, component specs
  final sofPayload = <int>[
    8,
    (height >> 8) & 0xFF,
    height & 0xFF,
    (width >> 8) & 0xFF,
    width & 0xFF,
    1,
    1,
    0x11,
    0,
  ];
  final sosPayload = <int>[1, 1, 0x00, 0x00, 0x3F, 0x00];

  final builder = BytesBuilder(copy: false)
    ..add(const <int>[0xFF, 0xD8])
    ..add(_jpegSegment(0xC4, dhtPayload));
  for (final seg in extraSegmentsBeforeSof) {
    builder.add(seg);
  }
  builder.add(_jpegSegment(0xC0, sofPayload));
  for (final seg in extraSegmentsAfterSof) {
    builder.add(seg);
  }
  builder
    ..add(_jpegSegment(0xDA, sosPayload))
    ..add(scanBytes);
  if (includeEoi) {
    builder.add(const <int>[0xFF, 0xD9]);
  }
  return builder.takeBytes();
}

Uint8List _riffChunk(String fourCC, List<int> payload) {
  final pad = payload.length & 1;
  final out = Uint8List(8 + payload.length + pad);
  for (var i = 0; i < 4; i++) {
    out[i] = fourCC.codeUnitAt(i);
  }
  ByteData.sublistView(out).setUint32(4, payload.length, Endian.little);
  out.setRange(8, 8 + payload.length, payload);
  return out;
}

Uint8List _buildWebpContainer(List<Uint8List> chunks) {
  final body = BytesBuilder(copy: false)..add(const <int>[0x57, 0x45, 0x42, 0x50]); // WEBP
  for (final c in chunks) {
    body.add(c);
  }
  final bodyBytes = body.takeBytes();
  final header = Uint8List(8);
  header.setRange(0, 4, const <int>[0x52, 0x49, 0x46, 0x46]); // RIFF
  ByteData.sublistView(header).setUint32(4, bodyBytes.length, Endian.little);
  return Uint8List.fromList(<int>[...header, ...bodyBytes]);
}

Uint8List _vp8lChunk(int width, int height, {int version = 0}) {
  final bits = ((width - 1) & 0x3FFF) |
      (((height - 1) & 0x3FFF) << 14) |
      ((version & 0x07) << 29);
  final payload = Uint8List(8);
  payload[0] = 0x2F;
  ByteData.sublistView(payload).setUint32(1, bits, Endian.little);
  return _riffChunk('VP8L', payload);
}

Uint8List _vp8xChunk({
  required int canvasWidth,
  required int canvasHeight,
  required int flags,
}) {
  final payload = Uint8List(10);
  payload[0] = flags;
  final cw = canvasWidth - 1;
  final ch = canvasHeight - 1;
  payload[4] = cw & 0xFF;
  payload[5] = (cw >> 8) & 0xFF;
  payload[6] = (cw >> 16) & 0xFF;
  payload[7] = ch & 0xFF;
  payload[8] = (ch >> 8) & 0xFF;
  payload[9] = (ch >> 16) & 0xFF;
  return _riffChunk('VP8X', payload);
}

void main() {
  group('PureDartImageSanitizer ([D-1704], REQ-05)', () {
    test(
      'JPEG strips APP1 (EXIF II/MM & XMP) and COM, preserves APP2 (ICC), APP14, and SOS+scan bytes verbatim, handles DHT before SOF0',
      () {
        for (final endian in <Endian>[Endian.big, Endian.little]) {
          final exifPayload = _buildExifTiff(
            orientation: 6,
            endian: endian,
            includeExifPrefix: true,
            secretNote: 'GPS_SECRET_COORD',
          );
          final xmpPayload = utf8.encode('http://ns.adobe.com/xap/1.0/\x00<xmp>secret</xmp>');
          final comPayload = utf8.encode('CAMERA_COMMENT_SECRET');
          final iccPayload = utf8.encode('ICC_PROFILE_KEEP');
          final adobePayload = <int>[0, 100, 0, 0, 0, 0, 0, 0, 0, 0, 0, 1];
          final scanBytes = <int>[0xDE, 0xAD, 0xBE, 0xEF, 0xFF, 0x00, 0xCA, 0xFE];

          final jpeg = _buildJpeg(
            width: 320,
            height: 240,
            extraSegmentsBeforeSof: <Uint8List>[
              _jpegSegment(0xE1, exifPayload),
              _jpegSegment(0xE1, xmpPayload),
              _jpegSegment(0xFE, comPayload),
            ],
            extraSegmentsAfterSof: <Uint8List>[
              _jpegSegment(0xE2, iccPayload),
              _jpegSegment(0xEE, adobePayload),
            ],
            scanBytes: scanBytes,
          );

          final res = PureDartImageSanitizer.validateAndStrip(
            bytes: jpeg,
            declaredMimeType: 'image/jpeg',
          );
          expect(res.ok, isTrue, reason: 'Failed for endian=$endian: ${res.error}');
          final out = res.value!;
          expect(out.width, 320);
          expect(out.height, 240);
          expect(out.exifOrientation, 6);

          final outLatin1 = latin1.decode(out.strippedBytes);
          expect(outLatin1, isNot(contains('GPS_SECRET_COORD')));
          expect(outLatin1, isNot(contains('<xmp>secret</xmp>')));
          expect(outLatin1, isNot(contains('CAMERA_COMMENT_SECRET')));
          expect(outLatin1, contains('ICC_PROFILE_KEEP'));

          // Verify SOS..EOI bytes are preserved 100% verbatim.
          final expectedTail = <int>[...scanBytes, 0xFF, 0xD9];
          expect(
            out.strippedBytes.sublist(out.strippedBytes.length - expectedTail.length),
            equals(expectedTail),
          );
        }

        // Orientation == 1 normalizes to null.
        final jpegOri1 = _buildJpeg(
          width: 100,
          height: 100,
          extraSegmentsBeforeSof: <Uint8List>[
            _jpegSegment(
              0xE1,
              _buildExifTiff(
                orientation: 1,
                endian: Endian.big,
                includeExifPrefix: true,
              ),
            ),
          ],
        );
        final res1 = PureDartImageSanitizer.validateAndStrip(
          bytes: jpegOri1,
          declaredMimeType: 'image/jpeg',
        );
        expect(res1.ok, isTrue);
        expect(res1.value!.exifOrientation, isNull);
      },
    );

    test(
      'PNG strips eXIf/tEXt/zTXt/iTXt, extracts Orientation, rejects APNG, CRC mismatch, and trailing polyglot',
      () {
        final png = _buildPng(
          width: 64,
          height: 48,
          extraChunksBeforeIdat: <Uint8List>[
            _pngChunk(
              'eXIf',
              _buildExifTiff(
                orientation: 6,
                endian: Endian.little,
                secretNote: 'PNG_EXIF_SECRET',
              ),
            ),
            _pngChunk('tEXt', utf8.encode('Author\x00SECRET_TEXT')),
            _pngChunk('zTXt', utf8.encode('Note\x00\x00SECRET_ZTXT')),
            _pngChunk('iTXt', utf8.encode('XML:com.adobe.xmp\x00\x00\x00\x00\x00SECRET_XMP')),
          ],
        );

        final res = PureDartImageSanitizer.validateAndStrip(
          bytes: png,
          declaredMimeType: 'image/png',
        );
        expect(res.ok, isTrue);
        final out = res.value!;
        expect(out.width, 64);
        expect(out.height, 48);
        expect(out.exifOrientation, 6);

        final strippedStr = latin1.decode(out.strippedBytes);
        expect(strippedStr, isNot(contains('PNG_EXIF_SECRET')));
        expect(strippedStr, isNot(contains('SECRET_TEXT')));
        expect(strippedStr, isNot(contains('SECRET_ZTXT')));
        expect(strippedStr, isNot(contains('SECRET_XMP')));

        // Stripped PNG must re-validate cleanly.
        final recheck = PureDartImageSanitizer.validateAndStrip(
          bytes: out.strippedBytes,
          declaredMimeType: 'image/png',
        );
        expect(recheck.ok, isTrue);
        expect(recheck.value!.exifOrientation, isNull);

        // APNG rejected
        final apng = _buildPng(
          width: 64,
          height: 48,
          extraChunksBeforeIdat: <Uint8List>[
            _pngChunk('acTL', const <int>[0, 0, 0, 2, 0, 0, 0, 0]),
          ],
        );
        final apngRes = PureDartImageSanitizer.validateAndStrip(
          bytes: apng,
          declaredMimeType: 'image/png',
        );
        expect(apngRes.ok, isFalse);
        expect(apngRes.error!.reason, 'INVALID_IMAGE_FORMAT');

        // CRC-32 mismatch rejected
        final badCrc = Uint8List.fromList(png);
        badCrc[16] ^= 0xFF;
        final crcRes = PureDartImageSanitizer.validateAndStrip(
          bytes: badCrc,
          declaredMimeType: 'image/png',
        );
        expect(crcRes.ok, isFalse);
        expect(crcRes.error!.reason, 'INVALID_IMAGE_FORMAT');

        // Trailing polyglot after IEND rejected
        final polyglot = _buildPng(
          width: 64,
          height: 48,
          trailingGarbage: const <int>[0x50, 0x4B, 0x03, 0x04],
        );
        final polyRes = PureDartImageSanitizer.validateAndStrip(
          bytes: polyglot,
          declaredMimeType: 'image/png',
        );
        expect(polyRes.ok, isFalse);
        expect(polyRes.error!.reason, 'INVALID_IMAGE_FORMAT');
      },
    );

    test(
      'WebP strips odd-length EXIF and XMP, clears VP8X 0x0C flags, recalculates riffSize, rejects animated WebP and VP8X dimension spoof',
      () {
        // Odd-length EXIF payload (27 bytes) + odd-length XMP payload (15 bytes)
        final oddExif = _buildExifTiff(
          orientation: 6,
          endian: Endian.big,
          secretNote: 'A', // 26 + 1 = 27 bytes (odd!)
        );
        expect(oddExif.length.isOdd, isTrue);
        final oddXmp = utf8.encode('<xmp>12345</xmp>'); // 16 bytes -> add 1 char
        final oddXmpBytes = Uint8List.fromList(<int>[...oddXmp, 0x20]); // 17 bytes (odd!)

        final webp = _buildWebpContainer(<Uint8List>[
          _vp8xChunk(
            canvasWidth: 200,
            canvasHeight: 150,
            flags: 0x20 | 0x08 | 0x04, // ICCP + EXIF + XMP
          ),
          _vp8lChunk(200, 150),
          _riffChunk('EXIF', oddExif),
          _riffChunk('XMP ', oddXmpBytes),
        ]);

        final res = PureDartImageSanitizer.validateAndStrip(
          bytes: webp,
          declaredMimeType: 'image/webp',
        );
        expect(res.ok, isTrue, reason: '${res.error}');
        final out = res.value!;
        expect(out.width, 200);
        expect(out.height, 150);
        expect(out.exifOrientation, 6);

        // Verify RIFF size == out.length - 8 and VP8X flags cleared 0x0C while preserving ICCP (0x20).
        final outBd = ByteData.sublistView(out.strippedBytes);
        expect(outBd.getUint32(4, Endian.little), out.strippedBytes.length - 8);
        expect(out.strippedBytes[20] & 0x0C, 0);
        expect(out.strippedBytes[20] & 0x20, 0x20);
        final outStr = latin1.decode(out.strippedBytes);
        expect(outStr, isNot(contains('EXIF')));
        expect(outStr, isNot(contains('XMP ')));

        // Re-validating stripped WebP succeeds cleanly.
        final recheck = PureDartImageSanitizer.validateAndStrip(
          bytes: out.strippedBytes,
          declaredMimeType: 'image/webp',
        );
        expect(recheck.ok, isTrue);

        // Animated WebP via VP8X flag 0x02 rejected
        final animFlagWebp = _buildWebpContainer(<Uint8List>[
          _vp8xChunk(canvasWidth: 100, canvasHeight: 100, flags: 0x02),
          _vp8lChunk(100, 100),
        ]);
        expect(
          PureDartImageSanitizer.validateAndStrip(
            bytes: animFlagWebp,
            declaredMimeType: 'image/webp',
          ).error?.reason,
          'INVALID_IMAGE_FORMAT',
        );

        // Animated WebP without flag but with ANIM/ANMF chunk rejected
        final animChunkWebp = _buildWebpContainer(<Uint8List>[
          _vp8xChunk(canvasWidth: 100, canvasHeight: 100, flags: 0x00),
          _riffChunk('ANIM', const <int>[0, 0, 0, 0, 0, 0]),
          _vp8lChunk(100, 100),
        ]);
        expect(
          PureDartImageSanitizer.validateAndStrip(
            bytes: animChunkWebp,
            declaredMimeType: 'image/webp',
          ).error?.reason,
          'INVALID_IMAGE_FORMAT',
        );

        // VP8X canvas spoof: 100x100 canvas hiding 5000x5000 VP8L bitstream rejected
        final spoofWebp = _buildWebpContainer(<Uint8List>[
          _vp8xChunk(canvasWidth: 100, canvasHeight: 100, flags: 0x00),
          _vp8lChunk(5000, 5000),
        ]);
        final spoofRes = PureDartImageSanitizer.validateAndStrip(
          bytes: spoofWebp,
          declaredMimeType: 'image/webp',
        );
        expect(spoofRes.ok, isFalse);
        expect(spoofRes.error!.reason, 'IMAGE_DIMENSIONS_EXCEEDED');
      },
    );

    test(
      'dimension, pixel, and aspect-ratio boundaries (1x1, 4096x4096, 2000x100 vs 0px, 4097x100, 2001x100)',
      () {
        expect(
          PureDartImageSanitizer.validateAndStrip(
            bytes: _buildPng(width: 1, height: 1),
            declaredMimeType: 'image/png',
          ).ok,
          isTrue,
        );
        expect(
          PureDartImageSanitizer.validateAndStrip(
            bytes: _buildPng(width: 4096, height: 4096),
            declaredMimeType: 'image/png',
          ).ok,
          isTrue,
        );
        expect(
          PureDartImageSanitizer.validateAndStrip(
            bytes: _buildPng(width: 2000, height: 100),
            declaredMimeType: 'image/png',
          ).ok,
          isTrue,
        );

        for (final bad in <(int, int)>[
          (0, 100),
          (100, 0),
          (4097, 100),
          (4097, 4096),
          (2001, 100),
          (100, 2001),
        ]) {
          final res = PureDartImageSanitizer.validateAndStrip(
            bytes: _buildPng(width: bad.$1, height: bad.$2),
            declaredMimeType: 'image/png',
          );
          expect(res.ok, isFalse, reason: 'Expected rejection for ${bad.$1}x${bad.$2}');
          expect(res.error!.reason, 'IMAGE_DIMENSIONS_EXCEEDED');
        }
      },
    );
  });

  group('InlineImageIngestor ([D-1709], [D-1710], REQ-05)', () {
    late InMemoryMediaBlobStore store;
    late InlineImageIngestor ingestor;

    setUp(() {
      store = InMemoryMediaBlobStore();
      ingestor = InlineImageIngestor(
        blobStore: store,
        redactor: SecretRedactor(
          initialSecrets: const <String>['sk-secret-caption-token'],
        ),
      );
    });

    test(
      'enforces 4-image max, uri rejection, MIME whitelist, data: rejection, and never echoes base64 in errors',
      () async {
        final pngB64 = base64Encode(_buildPng(width: 16, height: 16));

        // 4 images succeed
        final ok4 = await ingestor.ingestBatch(
          contextId: 'ctx:1',
          inputs: List<InlineImageInput>.generate(
            4,
            (i) => InlineImageInput(
              mimeType: 'image/png',
              data: base64Encode(_buildPng(width: 16 + i, height: 16)),
            ),
          ),
        );
        expect(ok4.ok, isTrue);
        expect(ok4.value!.length, 4);

        // 5 images rejected
        final bad5 = await ingestor.ingestBatch(
          contextId: 'ctx:1',
          inputs: List<InlineImageInput>.filled(
            5,
            InlineImageInput(mimeType: 'image/png', data: pngB64),
          ),
        );
        expect(bad5.ok, isFalse);
        expect(bad5.error!.reason, 'TOO_MANY_IMAGES');

        // uri rejected (including empty string)
        final badUri = await ingestor.ingestBatch(
          contextId: 'ctx:1',
          inputs: <InlineImageInput>[
            InlineImageInput(
              mimeType: 'image/png',
              data: pngB64,
              uri: 'file:///etc/passwd',
            ),
          ],
        );
        expect(badUri.ok, isFalse);
        expect(badUri.error!.reason, 'IMAGE_URI_NOT_SUPPORTED');

        // Unsupported MIME (SVG / GIF) rejected
        for (final badMime in <String>['image/svg+xml', 'image/gif']) {
          final res = await ingestor.ingestBatch(
            contextId: 'ctx:1',
            inputs: <InlineImageInput>[
              InlineImageInput(mimeType: badMime, data: pngB64),
            ],
          );
          expect(res.ok, isFalse);
          expect(res.error!.reason, 'INVALID_IMAGE_FORMAT');
        }

        // MIME spoof (PNG bytes declared as image/jpeg) rejected
        final spoofRes = await ingestor.ingestBatch(
          contextId: 'ctx:1',
          inputs: <InlineImageInput>[
            InlineImageInput(mimeType: 'image/jpeg', data: pngB64),
          ],
        );
        expect(spoofRes.ok, isFalse);
        expect(spoofRes.error!.reason, 'INVALID_IMAGE_FORMAT');

        // data: prefix rejected and input base64 not echoed in error message
        final sentinel = 'SENTINELBASE64PAYLOADXYZ1234';
        final dataPrefixRes = await ingestor.ingestBatch(
          contextId: 'ctx:1',
          inputs: <InlineImageInput>[
            InlineImageInput(
              mimeType: 'image/png',
              data: 'data:image/png;base64,$sentinel',
            ),
          ],
        );
        expect(dataPrefixRes.ok, isFalse);
        expect(dataPrefixRes.error!.reason, 'INVALID_IMAGE_BASE64');
        expect(dataPrefixRes.error!.message, isNot(contains(sentinel)));

        // Invalid base64 characters rejected without echoing payload
        final badB64Res = await ingestor.ingestBatch(
          contextId: 'ctx:1',
          inputs: <InlineImageInput>[
            InlineImageInput(
              mimeType: 'image/png',
              data: '!!!$sentinel!!!',
            ),
          ],
        );
        expect(badB64Res.ok, isFalse);
        expect(badB64Res.error!.reason, 'INVALID_IMAGE_BASE64');
        expect(badB64Res.error!.message, isNot(contains(sentinel)));
      },
    );

    test(
      'enforces pre-decode OOM character limit, 5 MiB exact vs 5 MiB + 1 B, and 12 MiB exact vs 12 MiB + 1 B per turn',
      () async {
        // Pre-decode early rejection for > 6,990,508 clean chars (and > 7,340,032 raw chars).
        final hugeB64 = 'A' * (InlineImageIngestor.maxCleanBase64CharsPerImage + 4);
        final preDecodeReject = await ingestor.ingestBatch(
          contextId: 'ctx:size',
          inputs: <InlineImageInput>[
            InlineImageInput(mimeType: 'image/png', data: hugeB64),
          ],
        );
        expect(preDecodeReject.ok, isFalse);
        expect(preDecodeReject.error!.reason, 'IMAGE_TOO_LARGE');
        expect(store.blobCountForTest('ctx:size'), 0);

        // Exact 5 MiB PNG succeeds; 5 MiB + 1 B fails with IMAGE_TOO_LARGE.
        final basePng = _buildPng(width: 16, height: 16, idatPayload: const <int>[]);
        final overhead = basePng.length;
        final exact5MiBPayload = Uint8List(5242880 - overhead);
        final png5MiB = _buildPng(width: 16, height: 16, idatPayload: exact5MiBPayload);
        expect(png5MiB.length, 5242880);

        final ok5MiB = await ingestor.ingestBatch(
          contextId: 'ctx:5mib',
          inputs: <InlineImageInput>[
            InlineImageInput(mimeType: 'image/png', data: base64Encode(png5MiB)),
          ],
        );
        expect(ok5MiB.ok, isTrue);

        final png5MiBPlus1 = _buildPng(
          width: 16,
          height: 16,
          idatPayload: Uint8List(5242881 - overhead),
        );
        expect(png5MiBPlus1.length, 5242881);
        final bad5MiBPlus1 = await ingestor.ingestBatch(
          contextId: 'ctx:5mib_over',
          inputs: <InlineImageInput>[
            InlineImageInput(mimeType: 'image/png', data: base64Encode(png5MiBPlus1)),
          ],
        );
        expect(bad5MiBPlus1.ok, isFalse);
        expect(bad5MiBPlus1.error!.reason, 'IMAGE_TOO_LARGE');

        // Exact 12 MiB (3 x 4 MiB) succeeds; 12 MiB + 1 B fails with TURN_IMAGE_BYTES_EXCEEDED and writes 0 blobs.
        final png4MiB = _buildPng(
          width: 16,
          height: 16,
          idatPayload: Uint8List(4194304 - overhead),
        );
        expect(png4MiB.length, 4194304);
        final png4MiBPlus1 = _buildPng(
          width: 16,
          height: 16,
          idatPayload: Uint8List(4194305 - overhead),
        );
        final b64_4MiB = base64Encode(png4MiB);
        final b64_4MiBPlus1 = base64Encode(png4MiBPlus1);

        final ok12MiB = await ingestor.ingestBatch(
          contextId: 'ctx:12mib',
          inputs: <InlineImageInput>[
            InlineImageInput(mimeType: 'image/png', data: b64_4MiB),
            InlineImageInput(mimeType: 'image/png', data: b64_4MiB),
            InlineImageInput(mimeType: 'image/png', data: b64_4MiB),
          ],
        );
        expect(ok12MiB.ok, isTrue);

        final bad12MiB = await ingestor.ingestBatch(
          contextId: 'ctx:12mib_over',
          inputs: <InlineImageInput>[
            InlineImageInput(mimeType: 'image/png', data: b64_4MiB),
            InlineImageInput(mimeType: 'image/png', data: b64_4MiB),
            InlineImageInput(mimeType: 'image/png', data: b64_4MiBPlus1),
          ],
        );
        expect(bad12MiB.ok, isFalse);
        expect(bad12MiB.error!.reason, 'TURN_IMAGE_BYTES_EXCEEDED');
        expect(store.blobCountForTest('ctx:12mib_over'), 0);
      },
    );

    test(
      'redacts secrets in caption while preserving structured sha256 and mediaId',
      () async {
        final pngBytes = _buildPng(width: 32, height: 32);
        final res = await ingestor.ingestBatch(
          contextId: 'ctx:redact',
          inputs: <InlineImageInput>[
            InlineImageInput(
              mimeType: 'image/png',
              data: base64Encode(pngBytes),
              caption: 'Screenshot with sk-secret-caption-token inside',
            ),
          ],
        );
        expect(res.ok, isTrue);
        final ref = res.value!.single;
        expect(ref.caption, contains('<REDACTED>'));
        expect(ref.caption, isNot(contains('sk-secret-caption-token')));
        expect(ImageAttachmentRef.isValidSha256(ref.sha256), isTrue);
        expect(ImageAttachmentRef.isValidMediaId(ref.mediaId), isTrue);
      },
    );
  });
}
