import 'dart:typed_data';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

String _hex64(String fill) => fill * 64;

ImageAttachmentRef _sampleRef({
  String fill = 'a',
  String mimeType = 'image/png',
  int byteLength = 1024,
  int width = 512,
  int height = 512,
  String? caption,
  int? exifOrientation,
  String sourceKind = 'inline_base64',
}) {
  final sha = _hex64(fill);
  return ImageAttachmentRef(
    mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
    sha256: sha,
    mimeType: mimeType,
    byteLength: byteLength,
    width: width,
    height: height,
    sourceKind: sourceKind,
    caption: caption,
    exifOrientation: exifOrientation,
  );
}

void main() {
  group('ImageAttachmentRef & MediaBlobStore [D-1701], [D-1710]', () {
    test('validates fields, normalizes exifOrientation 1 -> null, preserves 2..8', () {
      final normal = _sampleRef(exifOrientation: 1, caption: '   ');
      expect(normal.exifOrientation, isNull);
      expect(normal.caption, isNull);
      expect(normal.mediaId, equals('img_${'a' * 16}'));
      expect(normal.shortSha8, equals('aaaaaaaa'));
      expect(normal.fileExtension, equals('png'));
      expect(normal.blobFileName, equals('${'a' * 64}.png'));
      expect(normal.toJson().containsKey('exifOrientation'), isFalse);
      expect(normal.toJson().containsKey('caption'), isFalse);

      final rotated = _sampleRef(
        fill: 'b',
        mimeType: 'image/jpeg',
        exifOrientation: 6,
        caption: 'UI screenshot',
      );
      expect(rotated.exifOrientation, equals(6));
      expect(rotated.fileExtension, equals('jpg'));
      expect(rotated.toJson()['exifOrientation'], equals(6));
      expect(rotated.toJson()['caption'], equals('UI screenshot'));

      final roundTripped = ImageAttachmentRef.fromJson(rotated.toJson());
      expect(roundTripped, equals(rotated));

      final webp = _sampleRef(fill: 'c', mimeType: 'image/webp');
      expect(webp.fileExtension, equals('webp'));
    });

    test('rejects invalid mediaId, sha256, mimeType, dimensions, sourceKind, exifOrientation', () {
      expect(
        () => ImageAttachmentRef(
          mediaId: 'bad_id',
          sha256: _hex64('a'),
          mimeType: 'image/png',
          byteLength: 10,
          width: 10,
          height: 10,
        ),
        throwsFormatException,
      );
      expect(
        () => ImageAttachmentRef(
          mediaId: 'img_12345678',
          sha256: 'A' * 64,
          mimeType: 'image/png',
          byteLength: 10,
          width: 10,
          height: 10,
        ),
        throwsFormatException,
      );
      expect(
        () => ImageAttachmentRef(
          mediaId: 'img_12345678',
          sha256: _hex64('a'),
          mimeType: 'image/gif',
          byteLength: 10,
          width: 10,
          height: 10,
        ),
        throwsFormatException,
      );
      expect(
        () => ImageAttachmentRef(
          mediaId: 'img_12345678',
          sha256: _hex64('a'),
          mimeType: 'image/png',
          byteLength: 0,
          width: 10,
          height: 10,
        ),
        throwsFormatException,
      );
      expect(
        () => ImageAttachmentRef(
          mediaId: 'img_12345678',
          sha256: _hex64('a'),
          mimeType: 'image/png',
          byteLength: 10,
          width: 0,
          height: 10,
        ),
        throwsFormatException,
      );
      expect(
        () => ImageAttachmentRef(
          mediaId: 'img_12345678',
          sha256: _hex64('a'),
          mimeType: 'image/png',
          byteLength: 10,
          width: 10,
          height: -1,
        ),
        throwsFormatException,
      );
      expect(
        () => ImageAttachmentRef(
          mediaId: 'img_12345678',
          sha256: _hex64('a'),
          mimeType: 'image/png',
          byteLength: 10,
          width: 10,
          height: 10,
          sourceKind: '   ',
        ),
        throwsFormatException,
      );
      for (final invalidOrientation in const <int>[-1, 0, 9]) {
        expect(
          () => _sampleRef(exifOrientation: invalidOrientation),
          throwsFormatException,
        );
      }
      expect(
        () => ImageAttachmentRef.fromJson(<String, dynamic>{
          'mediaId': 123,
          'sha256': _hex64('a'),
          'mimeType': 'image/png',
          'byteLength': 10,
          'width': 10,
          'height': 10,
        }),
        throwsFormatException,
      );
    });

    test('redactCaption redacts caption only while preserving sha256 and mediaId [D-1710]', () {
      final sha = 'deadbeef' * 8;
      final redactor = SecretRedactor(
        initialSecrets: const <String>['deadbeef', 'sk-secret-token-12345'],
      );
      final ref = ImageAttachmentRef(
        mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
        sha256: sha,
        mimeType: 'image/png',
        byteLength: 512,
        width: 100,
        height: 100,
        caption: 'token=sk-secret-token-12345 deadbeef',
      );

      final redacted = ref.redactCaption(redactor);
      expect(redacted.sha256, equals(sha));
      expect(redacted.mediaId, equals(ref.mediaId));
      expect(redacted.caption, isNot(contains('sk-secret-token-12345')));
      expect(redacted.caption, contains('<REDACTED>'));

      final noCaption = _sampleRef();
      expect(identical(noCaption.redactCaption(redactor), noCaption), isTrue);
    });

    test('NoopMediaBlobStore returns EIO on write/read and false on exists', () async {
      const store = NoopMediaBlobStore();
      final ref = _sampleRef();
      final item = MediaBlobWriteItem(ref: ref, strippedBytes: Uint8List(4));

      final putRes = await store.putBlob(contextId: 'chat:main', item: item);
      expect(putRes.ok, isFalse);
      expect(putRes.error!.code, equals(SyscallErrorCode.eio));
      expect(putRes.error!.reason, equals('MEDIA_BLOB_STORE_UNAVAILABLE'));

      final readRes = await store.readBlob(
        contextId: 'chat:main',
        sha256: ref.sha256,
        mimeType: ref.mimeType,
      );
      expect(readRes.ok, isFalse);
      expect(readRes.error!.code, equals(SyscallErrorCode.eio));

      final existsRes = await store.existsBlob(
        contextId: 'chat:main',
        sha256: ref.sha256,
        mimeType: ref.mimeType,
      );
      expect(existsRes.ok, isTrue);
      expect(existsRes.value, isFalse);
    });

    test('InMemoryMediaBlobStore enforces 50-blob / 100 MiB net-new batch quota & dedup', () async {
      final store = InMemoryMediaBlobStore();
      final refs = <ImageAttachmentRef>[];
      for (var i = 0; i < 49; i++) {
        final sha = i.toRadixString(16).padLeft(64, '0');
        final ref = ImageAttachmentRef(
          mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
          sha256: sha,
          mimeType: 'image/png',
          byteLength: 16,
          width: 16,
          height: 16,
        );
        refs.add(ref);
        final res = await store.putBlob(
          contextId: 'ctx:1',
          item: MediaBlobWriteItem(ref: ref, strippedBytes: Uint8List(16)),
        );
        expect(res.ok, isTrue);
      }
      expect(store.blobCountForTest('ctx:1'), equals(49));

      // Adding 2 net-new blobs at 49/50 must fail atomically with 0 writes.
      final sha50 = 50.toRadixString(16).padLeft(64, '0');
      final sha51 = 51.toRadixString(16).padLeft(64, '0');
      final ref50 = ImageAttachmentRef(
        mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha50),
        sha256: sha50,
        mimeType: 'image/png',
        byteLength: 16,
        width: 16,
        height: 16,
      );
      final ref51 = ImageAttachmentRef(
        mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha51),
        sha256: sha51,
        mimeType: 'image/png',
        byteLength: 16,
        width: 16,
        height: 16,
      );
      final overCount = await store.putBlobsBatch(
        contextId: 'ctx:1',
        items: <MediaBlobWriteItem>[
          MediaBlobWriteItem(ref: ref50, strippedBytes: Uint8List(16)),
          MediaBlobWriteItem(ref: ref51, strippedBytes: Uint8List(16)),
        ],
      );
      expect(overCount.ok, isFalse);
      expect(overCount.error!.code, equals(SyscallErrorCode.edquot));
      expect(overCount.error!.reason, equals('MEDIA_QUOTA_EXCEEDED'));
      expect(store.blobCountForTest('ctx:1'), equals(49));

      // Adding 1 net-new blob reaches exactly 50/50.
      final exact50 = await store.putBlob(
        contextId: 'ctx:1',
        item: MediaBlobWriteItem(ref: ref50, strippedBytes: Uint8List(16)),
      );
      expect(exact50.ok, isTrue);
      expect(store.blobCountForTest('ctx:1'), equals(50));

      // Re-uploading an already-present SHA-256 at 50/50 has net-new 0 and succeeds.
      final dupRes = await store.putBlob(
        contextId: 'ctx:1',
        item: MediaBlobWriteItem(ref: refs.first, strippedBytes: Uint8List(16)),
      );
      expect(dupRes.ok, isTrue);
      expect(store.blobCountForTest('ctx:1'), equals(50));

      // Byte quota: exact limit succeeds, +1 byte fails with 0 net-new writes.
      final byteStore = InMemoryMediaBlobStore(maxBytesPerContext: 100);
      final b1 = _sampleRef(fill: '1', byteLength: 60);
      final b2 = _sampleRef(fill: '2', byteLength: 40);
      final b3 = _sampleRef(fill: '3', byteLength: 1);
      expect(
        (await byteStore.putBlobsBatch(
          contextId: 'ctx:bytes',
          items: <MediaBlobWriteItem>[
            MediaBlobWriteItem(ref: b1, strippedBytes: Uint8List(60)),
            MediaBlobWriteItem(ref: b2, strippedBytes: Uint8List(40)),
          ],
        ))
            .ok,
        isTrue,
      );
      expect(byteStore.totalBytesForTest('ctx:bytes'), equals(100));

      final overBytes = await byteStore.putBlob(
        contextId: 'ctx:bytes',
        item: MediaBlobWriteItem(ref: b3, strippedBytes: Uint8List(1)),
      );
      expect(overBytes.ok, isFalse);
      expect(overBytes.error!.code, equals(SyscallErrorCode.edquot));
      expect(overBytes.error!.reason, equals('MEDIA_QUOTA_EXCEEDED'));
      expect(byteStore.totalBytesForTest('ctx:bytes'), equals(100));

      // Context isolation & read/remove helpers.
      final missingInOther = await byteStore.existsBlob(
        contextId: 'ctx:other',
        sha256: b1.sha256,
        mimeType: b1.mimeType,
      );
      expect(missingInOther.value, isFalse);
      expect(
        byteStore.removeBlobForTest(
          contextId: 'ctx:bytes',
          sha256: b1.sha256,
          mimeType: b1.mimeType,
        ),
        isTrue,
      );
      final readRemoved = await byteStore.readBlob(
        contextId: 'ctx:bytes',
        sha256: b1.sha256,
        mimeType: b1.mimeType,
      );
      expect(readRemoved.ok, isFalse);
      expect(readRemoved.error!.code, equals(SyscallErrorCode.enoent));
      expect(readRemoved.error!.reason, equals('MEDIA_BLOB_NOT_FOUND'));
    });
  });

  group('CanonicalUserTurn, ProjectedMessage & DirtySwapRecord [D-1701], [D-1708]', () {
    test('const CanonicalUserTurn compatibility, immutability, and JSON backward compatibility', () {
      const legacyTurn = CanonicalUserTurn(text: 'hello');
      expect(legacyTurn.images, isEmpty);
      expect(() => legacyTurn.images.add(_sampleRef()), throwsUnsupportedError);
      expect(legacyTurn.toJson().containsKey('images'), isFalse);
      expect(legacyTurn.toJson(), equals(<String, dynamic>{
        'turnType': 'user',
        'text': 'hello',
      }));

      final parsedLegacy = CanonicalUserTurn.fromJson(<String, dynamic>{
        'turnType': 'user',
        'text': 'hello',
      });
      expect(parsedLegacy.images, isEmpty);

      final img = _sampleRef(fill: 'd', exifOrientation: 6);
      final mutableInput = <ImageAttachmentRef>[img];
      final withImg = CanonicalUserTurn.withImages(
        text: 'look at this',
        images: mutableInput,
      );
      mutableInput.clear();
      expect(withImg.images, hasLength(1));
      expect(() => withImg.images.add(img), throwsUnsupportedError);

      final json = withImg.toJson();
      expect(json['images'], isA<List<dynamic>>());
      final restored = CanonicalUserTurn.fromJson(json);
      expect(restored.text, equals('look at this'));
      expect(restored.images, equals(<ImageAttachmentRef>[img]));

      expect(
        () => CanonicalUserTurn.fromJson(<String, dynamic>{
          'turnType': 'user',
          'text': 'bad',
          'images': 'not-a-list',
        }),
        throwsFormatException,
      );

      final msg = ProjectedMessage(
        role: ProjectedRole.user,
        content: 'hi',
        images: <ImageAttachmentRef>[img],
        segmentIndex: 2,
      );
      expect(() => msg.images.add(img), throwsUnsupportedError);
    });

    test('DirtySwapRecord JSON round-trip, backward compat, and DeterministicDirtyPageSummarizer', () async {
      final img = _sampleRef(fill: 'e', width: 1280, height: 720);
      final turn = CanonicalUserTurn.withImages(
        text: 'check layout',
        images: <ImageAttachmentRef>[img],
      );
      final now = DateTime.utc(2026, 12, 15, 10, 0, 0);

      final record = DirtyPageSwapper.buildDirtySwapRecord(
        turn: turn,
        swapBatchId: 'swap_0001',
        summaryPageId: 'pg_0005',
        pageId: 'pg_0001',
        sessionId: 'sess-1',
        pid: 1,
        createdAtTurn: 1,
        originalTokens: 42,
        swappedAtUtc: now,
      );
      expect(record.images, equals(<ImageAttachmentRef>[img]));
      expect(() => record.images.add(img), throwsUnsupportedError);
      expect(record.toJson()['images'], isA<List<dynamic>>());

      final restored = DirtySwapRecord.fromJson(record.toJson());
      expect(restored.images, equals(<ImageAttachmentRef>[img]));

      // Text-only record omits 'images' key for backward compatibility.
      final textRecord = DirtyPageSwapper.buildDirtySwapRecord(
        turn: const CanonicalUserTurn(text: 'plain'),
        swapBatchId: 'swap_0001',
        summaryPageId: 'pg_0005',
        pageId: 'pg_0002',
        sessionId: 'sess-1',
        pid: 1,
        createdAtTurn: 2,
        originalTokens: 10,
        swappedAtUtc: now,
      );
      expect(textRecord.toJson().containsKey('images'), isFalse);
      expect(DirtySwapRecord.fromJson(textRecord.toJson()).images, isEmpty);

      // Invalid 'images' field throws FormatException.
      final badJson = textRecord.toJson()..['images'] = 42;
      expect(() => DirtySwapRecord.fromJson(badJson), throwsFormatException);

      // Summarizer includes deterministic attached image metadata and sys_mem_pagein hint.
      const summarizer = DeterministicDirtyPageSummarizer();
      final summary = await summarizer.summarize(
        summaryPageId: 'pg_0005',
        swapBatchId: 'swap_0001',
        evictedPageIds: const <String>['pg_0001'],
        originalTokens: 42,
        turns: <CanonicalTurn>[turn],
      );
      expect(
        summary,
        contains(
          '- Attached images: ${img.mediaId} (image/png 1280x720) — re-inspect via sys_mem_pagein({"mediaId": "${img.mediaId}"})',
        ),
      );
    });
  });

  group('EphemeralTailSegment 2-slot separation & CanonicalIrProjector [D-1701], [D-1703]', () {
    test('2-slot separation, idempotent enqueue, 5th image EDQUOT, and clearAllEphemeral', () {
      final tail = EphemeralTailSegment();
      expect(tail.hasInitialUserTurnPending, isFalse);
      expect(tail.activeProjectedImages, isEmpty);

      final img1 = _sampleRef(fill: '1');
      final img2 = _sampleRef(fill: '2', exifOrientation: 6);
      final img3 = _sampleRef(fill: '3');
      final img4 = _sampleRef(fill: '4');
      final img5 = _sampleRef(fill: '5');

      // Image-only turn still marks initial user turn as pending.
      tail.currentUserImages = <ImageAttachmentRef>[img1];
      expect(tail.hasInitialUserTurnPending, isTrue);
      expect(tail.renderTailContent(), isNull);
      expect(tail.activeProjectedImages, equals(<ImageAttachmentRef>[img1]));

      // Enqueue paged-in images up to 4 total, with idempotent re-enqueue.
      expect(tail.enqueuePagedInImage(img2).ok, isTrue);
      expect(tail.enqueuePagedInImage(img2).ok, isTrue); // idempotent
      expect(tail.enqueuePagedInImage(img3).ok, isTrue);
      expect(tail.enqueuePagedInImage(img4).ok, isTrue);
      expect(tail.activeProjectedImages, hasLength(4));

      // 5th distinct image is rejected with EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED.
      final fifth = tail.enqueuePagedInImage(img5);
      expect(fifth.ok, isFalse);
      expect(fifth.error!.code, equals(SyscallErrorCode.edquot));
      expect(fifth.error!.reason, equals('STEP_IMAGE_LIMIT_EXCEEDED'));
      expect(fifth.error!.recoverable, isTrue);
      expect(tail.activeProjectedImages, hasLength(4));

      final projectedText = tail.renderProjectedTailText();
      expect(projectedText, isNotNull);
      expect(projectedText, contains('[PagedInImage ${img2.mediaId}:'));
      expect(
        projectedText,
        contains(
          '[ImageNote ${img2.mediaId}: EXIF Orientation=6 was stripped; pixels are stored unrotated.]',
        ),
      );

      tail.clearAllEphemeral();
      expect(tail.hasInitialUserTurnPending, isFalse);
      expect(tail.currentUserImages, isEmpty);
      expect(tail.pagedInImages, isEmpty);
      expect(tail.activeProjectedImages, isEmpty);
      expect(tail.renderProjectedTailText(), isNull);
    });

    test('projects Segment 1 stubs (text+image, image-only, exifOrientation) and Segment 2 images', () {
      final memory = VirtualContextMemory(
        sessionId: 'sess-proj',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'sys',
          tools: const <SyscallToolSchema>[],
        ),
      );
      final imgNormal = _sampleRef(fill: 'a', width: 800, height: 600, byteLength: 2048);
      final imgRotated = _sampleRef(
        fill: 'b',
        mimeType: 'image/jpeg',
        width: 640,
        height: 480,
        byteLength: 4096,
        exifOrientation: 6,
      );

      // Segment 1: text + image, and image-only turn.
      memory.appendUserTurn('describe this', images: <ImageAttachmentRef>[imgNormal]);
      memory.appendUserTurn('', images: <ImageAttachmentRef>[imgRotated]);

      // Segment 2: active Step 1 image-only turn with exifOrientation: 6.
      memory.ephemeralSegment.currentUserImages = <ImageAttachmentRef>[imgRotated];

      const projector = CanonicalIrProjector();
      final projected = projector.project(
        memory,
        targetProvider: 'openai',
        targetModel: 'gpt-4o',
      );

      // [0] system, [1] user(text+stub), [2] user(stub-only), [3] segment 2 tail
      expect(projected.messages, hasLength(4));

      final seg1TextAndImg = projected.messages[1];
      expect(seg1TextAndImg.segmentIndex, equals(1));
      expect(seg1TextAndImg.images, isEmpty);
      expect(
        seg1TextAndImg.content,
        equals('describe this\n\n${CanonicalIrProjector.formatImageRefStub(imgNormal)}'),
      );
      expect(seg1TextAndImg.content, isNot(contains('exif_orientation:')));
      expect(
        seg1TextAndImg.content,
        contains('sys_mem_pagein({"mediaId":"${imgNormal.mediaId}"})'),
      );

      final seg1ImgOnly = projected.messages[2];
      expect(seg1ImgOnly.segmentIndex, equals(1));
      expect(seg1ImgOnly.images, isEmpty);
      expect(seg1ImgOnly.content.startsWith('[ImageRef '), isTrue);
      expect(seg1ImgOnly.content, contains('exif_orientation: 6'));

      final seg2Tail = projected.messages[3];
      expect(seg2Tail.segmentIndex, equals(2));
      expect(seg2Tail.images, equals(<ImageAttachmentRef>[imgRotated]));
      expect(
        seg2Tail.content,
        contains(
          '[ImageNote ${imgRotated.mediaId}: EXIF Orientation=6 was stripped; pixels are stored unrotated.]',
        ),
      );
    });
  });

  group('TokenEstimator 512px tile formula & ContextPager budget guard [D-1703]', () {
    test('estimateImageTokens matches exact 512px tile boundary values', () {
      const estimator = TokenEstimator();
      expect(
        estimator.estimateImageTokens(_sampleRef(width: 1, height: 1)),
        equals(255),
      );
      expect(
        estimator.estimateImageTokens(_sampleRef(width: 512, height: 512)),
        equals(255),
      );
      expect(
        estimator.estimateImageTokens(_sampleRef(width: 1024, height: 1024)),
        equals(765),
      );
      expect(
        estimator.estimateImageTokens(_sampleRef(width: 2048, height: 2048)),
        equals(2805),
      );
      expect(
        estimator.estimateImageTokens(_sampleRef(width: 4096, height: 4096)),
        equals(2805),
      );
    });

    test('Segment 2 counts image tokens while Segment 1 counts stub text only; tight budget triggers CONTEXT_FRAME_EXCEEDED', () async {
      const estimator = TokenEstimator();
      final memory = VirtualContextMemory(
        sessionId: 'sess-budget',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'sys',
          tools: const <SyscallToolSchema>[],
        ),
        estimator: estimator,
      );
      final largeImg = _sampleRef(fill: 'f', width: 2048, height: 2048);

      // While in Segment 2, estimate includes 2805 image tokens.
      memory.ephemeralSegment.currentUserInput = 'inspect';
      memory.ephemeralSegment.currentUserImages = <ImageAttachmentRef>[largeImg];
      final seg2Tokens =
          estimator.estimateEphemeralSegmentTokens(memory.ephemeralSegment);
      expect(seg2Tokens, greaterThanOrEqualTo(2805));

      // Tight context window (e.g. 2048 total -> 1536 effective input budget) triggers EDQUOT: CONTEXT_FRAME_EXCEEDED.
      const pager = ContextPager(estimator: estimator);
      final model = const ModelIdentifier(
        provider: LlmProviderId.openai,
        modelName: 'gpt-4o',
      );
      final budgetRes = await pager.prepareFrameForModelAsync(
        memory: memory,
        targetModel: model,
        windowSpec: const ContextWindowSpec(contextWindowTokens: 2048),
      );
      expect(budgetRes.ok, isFalse);
      expect(budgetRes.error!.code, equals(SyscallErrorCode.edquot));
      expect(budgetRes.error!.reason, equals('CONTEXT_FRAME_EXCEEDED'));

      // After committing to Segment 1 and clearing ephemeral, estimate drops to stub text length only.
      memory.appendUserTurn('inspect', images: <ImageAttachmentRef>[largeImg]);
      memory.ephemeralSegment.clearAllEphemeral();
      final seg1TurnTokens =
          estimator.estimateTurnTokens(memory.historySegment.turns.first);
      expect(seg1TurnTokens, lessThan(200));
    });
  });

  group('LlmChatRequest resolvedImages & preflightVisionCapability [D-1705]', () {
    test('hasImageInput, immutable resolvedImages, and requireImageBytes', () {
      final img = _sampleRef(fill: '9');
      final bytes = Uint8List.fromList(<int>[1, 2, 3, 4]);
      final prompt = ProjectedPrompt(
        messages: <ProjectedMessage>[
          ProjectedMessage(
            role: ProjectedRole.user,
            content: 'hi',
            images: <ImageAttachmentRef>[img],
            segmentIndex: 2,
          ),
        ],
        tools: const <SyscallToolSchema>[],
      );
      final request = LlmChatRequest(
        sessionId: 'sess-1',
        sessionUuid: 'uuid-1',
        model: const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'gpt-4o',
        ),
        prompt: prompt,
        resolvedImages: <String, Uint8List>{img.mediaId: bytes},
        preflightVisionCapability: VisionCapability.supported,
      );

      expect(request.hasImageInput, isTrue);
      expect(request.preflightVisionCapability, equals(VisionCapability.supported));
      expect(request.requireImageBytes(img), equals(bytes));
      expect(
        () => request.resolvedImages['other'] = Uint8List(1),
        throwsUnsupportedError,
      );

      final missingRef = _sampleRef(fill: '8');
      expect(
        () => request.requireImageBytes(missingRef),
        throwsA(
          isA<LlmDriverException>().having(
            (e) => e.error.reason,
            'error.reason',
            'MEDIA_BLOB_NOT_FOUND',
          ),
        ),
      );
    });
  });
}
