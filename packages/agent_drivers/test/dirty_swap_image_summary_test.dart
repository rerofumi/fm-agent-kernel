import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

ImageAttachmentRef _sampleImageRef(
  String shaChar, {
  String mimeType = 'image/png',
  int width = 800,
  int height = 600,
  int byteLength = 12345,
  String? caption,
  int? exifOrientation,
}) {
  final sha = shaChar * 64;
  return ImageAttachmentRef(
    mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
    sha256: sha,
    mimeType: mimeType,
    byteLength: byteLength,
    width: width,
    height: height,
    caption: caption,
    exifOrientation: exifOrientation,
  );
}

ProcessControlBlock _createPcb({
  required Directory workspaceDir,
  String sessionId = 'sess_swap_img',
  int pid = 1,
  ProcessProfileId? profile,
  Set<CapRight>? rights,
}) {
  final ns = VfsNamespace(workspaceHostRoot: workspaceDir.path);
  final cspace = CapabilityTable(
    initialEntries: <CapabilityEntry>[
      CapabilityEntry(
        handle: const CapHandle('cap_default'),
        resourceScope: '/workspace',
        rights: rights ??
            const <CapRight>{
              CapRight.read,
              CapRight.memManage,
              CapRight.vcsRead,
            },
      ),
    ],
  );
  final mem = VirtualContextMemory(
    sessionId: sessionId,
    systemInstruction: PinnedSystemInstruction(
      instruction: 'System prompt',
      tools: <SyscallToolSchema>[buildMemPageinToolSchema()],
    ),
  );
  return ProcessControlBlock(
    pid: pid,
    name: 'test-agent-$pid',
    ring: ProtectionRing.ring2,
    profile: profile,
    cspace: cspace,
    quota: ResourceQuota.stage1Default,
    namespace: ns,
    memory: mem,
  );
}

void main() {
  group('DirtySwapRecord, JsonlDirtySwapStore & sys_mem_pagein mediaId ([D-1708], [D-1710], [D-1711])', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_dirty_swap_img_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'JsonlDirtySwapStore round-trips DirtySwapRecord.images, protects sha256/mediaId from short secret redaction, and supports legacy JSONL without images',
      () async {
        const sha = 'a1b2c3d4e5f60718a1b2c3d4e5f60718a1b2c3d4e5f60718a1b2c3d4e5f60718';
        final redactor = SecretRedactor(
          initialSecrets: const <String>['a1b2c3d4', 'sk-dirty-secret-123'],
        );
        final img = ImageAttachmentRef(
          mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
          sha256: sha,
          mimeType: 'image/jpeg',
          byteLength: 54321,
          width: 1280,
          height: 720,
          caption: 'Caption secret sk-dirty-secret-123 and hex a1b2c3d4',
          exifOrientation: 6,
        );

        final swapStore = JsonlDirtySwapStore(
          workspaceHostRoot: tempRoot.path,
          redactor: redactor,
        );

        final record = DirtySwapRecord(
          swapBatchId: 'swp_0001',
          summaryPageId: 'pg_0010',
          pageId: 'pg_0001',
          sessionId: 'sess_1',
          pid: 1,
          createdAtTurn: 1,
          turnType: 'user',
          content: 'User prompt with sk-dirty-secret-123',
          images: <ImageAttachmentRef>[img],
          originalTokens: 42,
          swappedAtUtc: DateTime.utc(2026, 12, 15, 8, 0, 0),
        );

        final writeRes = await swapStore.writeBackTurnGroups(
          sessionId: 'sess_1',
          pid: 1,
          swapBatchId: 'swp_0001',
          summaryPageId: 'pg_0010',
          records: <DirtySwapRecord>[record],
        );
        expect(writeRes.ok, isTrue);

        // Append a legacy JSONL line without `'images'` field to verify backward compatibility.
        final swapFile = File(swapStore.swapFilePath(sessionId: 'sess_1', pid: 1));
        swapFile.writeAsStringSync(
          '${jsonEncode(<String, dynamic>{
            'swapBatchId': 'swp_0001',
            'summaryPageId': 'pg_0010',
            'pageId': 'pg_0002',
            'sessionId': 'sess_1',
            'pid': 1,
            'createdAtTurn': 1,
            'turnType': 'assistant',
            'content': 'Legacy assistant reply',
            'originalTokens': 12,
            'swappedAtUtc': '2026-12-15T08:00:00.000Z',
          })}\n',
          mode: FileMode.append,
        );

        final readRes = await swapStore.readSwappedPages(
          sessionId: 'sess_1',
          pid: 1,
          swapBatchId: 'swp_0001',
        );
        expect(readRes.ok, isTrue);
        final records = readRes.value!;
        expect(records.length, 2);

        final restoredUser = records[0];
        expect(restoredUser.content, isNot(contains('sk-dirty-secret-123')));
        expect(restoredUser.images.length, 1);
        final restoredImg = restoredUser.images.single;
        expect(restoredImg.sha256, sha);
        expect(restoredImg.mediaId, 'img_a1b2c3d4e5f60718');
        expect(restoredImg.exifOrientation, 6);
        expect(restoredImg.caption, contains('<REDACTED>'));
        expect(restoredImg.caption, isNot(contains('sk-dirty-secret-123')));

        final legacyAssistant = records[1];
        expect(legacyAssistant.images, isEmpty);

        // DeterministicDirtyPageSummarizer includes image metadata and sys_mem_pagein guidance
        const summarizer = DeterministicDirtyPageSummarizer();
        final summary = await summarizer.summarize(
          summaryPageId: 'pg_0010',
          swapBatchId: 'swp_0001',
          evictedPageIds: const <String>['pg_0001'],
          originalTokens: 120,
          turns: <CanonicalTurn>[
            CanonicalUserTurn.withImages(
              text: 'Analyze architecture diagram',
              images: <ImageAttachmentRef>[img],
            ),
          ],
        );
        expect(summary, contains(img.mediaId));
        expect(summary, contains('image/jpeg'));
        expect(summary, contains('1280x720'));
        expect(summary, contains('sys_mem_pagein'));
      },
    );

    test(
      'sys_mem_pagein supports mediaId re-projection from Segment 1 and DirtySwap, enforces security boundaries, and appends image stubs on DirtySwap pageId restore',
      () async {
        final blobStore = FileMediaBlobStore(stateRootDir: tempRoot.path);
        final swapStore = JsonlDirtySwapStore(workspaceHostRoot: tempRoot.path);
        final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
        final hostFs = HostFsDriver(namespace: ns);

        final img1 = _sampleImageRef('1', exifOrientation: 6);
        final img2 = _sampleImageRef('2');
        final img3 = _sampleImageRef('3');
        final img4 = _sampleImageRef('4');
        final img5 = _sampleImageRef('5');
        final otherCtxImg = _sampleImageRef('f');

        const contextId = 'chat:direct:kurumi';
        for (final ref in <ImageAttachmentRef>[img1, img2, img3, img4, img5]) {
          final put = await blobStore.putBlob(
            contextId: contextId,
            item: MediaBlobWriteItem(
              ref: ref,
              strippedBytes: Uint8List.fromList(<int>[1, 2, 3, 4]),
            ),
          );
          expect(put.ok, isTrue);
        }
        // Put another image only in a different context
        await blobStore.putBlob(
          contextId: 'chat:direct:other',
          item: MediaBlobWriteItem(
            ref: otherCtxImg,
            strippedBytes: Uint8List.fromList(<int>[9, 9, 9]),
          ),
        );

        final pcb = _createPcb(workspaceDir: tempRoot);
        pcb.memory.appendUserTurn(
          'See images',
          images: <ImageAttachmentRef>[img1, img2, img3, img4, img5],
        );

        final def = buildMemPageinSyscallDefinition(
          hostFsDriver: hostFs,
          dirtySwapBackend: swapStore,
          mediaBlobStore: blobStore,
          contextIdProvider: () => contextId,
        );

        var seq = 0;
        Future<SyscallResult<Map<String, dynamic>>> invoke(
          Map<String, dynamic> args, {
          ProcessControlBlock? targetPcb,
        }) async {
          final validationErr = def.validateArgs?.call(args);
          if (validationErr != null) {
            return SyscallResult<Map<String, dynamic>>.failure(validationErr);
          }
          final p = targetPcb ?? pcb;
          seq += 1;
          return def.handler(
            SyscallExecutionContext(
              pcb: p,
              context: SyscallContext(
                sessionId: p.memory.sessionId,
                pid: p.pid,
                capHandle: const CapHandle('cap_default'),
              ),
              syscallName: 'sys_mem_pagein',
              args: args,
              syscallSeq: seq,
            ),
          );
        }

        // 1. Both pageId and mediaId -> EINVAL: AMBIGUOUS_PAGEIN_TARGET
        final bothRes = await invoke(<String, dynamic>{
          'pageId': 'pg_0001',
          'mediaId': img1.mediaId,
        });
        expect(bothRes.ok, isFalse);
        expect(bothRes.error!.code, SyscallErrorCode.einval);
        expect(bothRes.error!.reason, 'AMBIGUOUS_PAGEIN_TARGET');

        // 2. Neither -> EINVAL: INVALID_PAGE_ID (backward compatible)
        final emptyRes = await invoke(const <String, dynamic>{});
        expect(emptyRes.ok, isFalse);
        expect(emptyRes.error!.code, SyscallErrorCode.einval);
        expect(emptyRes.error!.reason, 'INVALID_PAGE_ID');

        // 3. Invalid mediaId format -> EINVAL: INVALID_MEDIA_ID
        final badMediaIdRes = await invoke(const <String, dynamic>{
          'mediaId': 'bad_id',
        });
        expect(badMediaIdRes.ok, isFalse);
        expect(badMediaIdRes.error!.code, SyscallErrorCode.einval);
        expect(badMediaIdRes.error!.reason, 'INVALID_MEDIA_ID');

        // 4. WebResearcher profile denied -> EPERM: MEDIA_ACCESS_DENIED
        final webPcb = _createPcb(
          workspaceDir: tempRoot,
          pid: 2,
          profile: ProcessProfileId.webResearcher,
        );
        final webRes = await invoke(
          <String, dynamic>{'mediaId': img1.mediaId},
          targetPcb: webPcb,
        );
        expect(webRes.ok, isFalse);
        expect(webRes.error!.code, SyscallErrorCode.eperm);
        expect(webRes.error!.reason, 'MEDIA_ACCESS_DENIED');

        // 5. Cross-context mediaId not in this session's history -> ENOENT: MEDIA_NOT_IN_CONTEXT_HISTORY
        final foreignRes = await invoke(<String, dynamic>{
          'mediaId': otherCtxImg.mediaId,
        });
        expect(foreignRes.ok, isFalse);
        expect(foreignRes.error!.code, SyscallErrorCode.enoent);
        expect(foreignRes.error!.reason, 'MEDIA_NOT_IN_CONTEXT_HISTORY');

        // 6. Valid mediaId schedules into Segment 2 pagedInImages with base64-free response
        final ok1 = await invoke(<String, dynamic>{'mediaId': img1.mediaId});
        expect(ok1.ok, isTrue);
        final val1 = ok1.value!;
        expect(val1['mediaId'], img1.mediaId);
        expect(val1['source'], 'media_blob');
        expect(val1['exifOrientation'], 6);
        expect(val1['projectedForNextStep'], isTrue);
        expect(jsonEncode(val1), isNot(contains('AQIDBA==')));
        expect(pcb.memory.ephemeralSegment.pagedInImages.length, 1);

        // Idempotent duplicate mediaId succeeds without adding a duplicate
        final ok1Dup = await invoke(<String, dynamic>{'mediaId': img1.mediaId});
        expect(ok1Dup.ok, isTrue);
        expect(pcb.memory.ephemeralSegment.pagedInImages.length, 1);

        // Up to 4 images succeed; 5th fails with EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED
        expect((await invoke(<String, dynamic>{'mediaId': img2.mediaId})).ok, isTrue);
        expect((await invoke(<String, dynamic>{'mediaId': img3.mediaId})).ok, isTrue);
        expect((await invoke(<String, dynamic>{'mediaId': img4.mediaId})).ok, isTrue);
        final fifthRes = await invoke(<String, dynamic>{'mediaId': img5.mediaId});
        expect(fifthRes.ok, isFalse);
        expect(fifthRes.error!.code, SyscallErrorCode.edquot);
        expect(fifthRes.error!.reason, 'STEP_IMAGE_LIMIT_EXCEEDED');

        // 7. Missing backing blob on disk -> ENOENT: MEDIA_BLOB_NOT_FOUND
        pcb.memory.ephemeralSegment.clearPagedInImages();
        final blobFile = File(
          blobStore.blobFilePath(
            contextId: contextId,
            sha256: img1.sha256,
            mimeType: img1.mimeType,
          ),
        );
        blobFile.deleteSync();
        final missingRes = await invoke(<String, dynamic>{'mediaId': img1.mediaId});
        expect(missingRes.ok, isFalse);
        expect(missingRes.error!.code, SyscallErrorCode.enoent);
        expect(missingRes.error!.reason, 'MEDIA_BLOB_NOT_FOUND');

        // 8. Swapped-out image resolved from DirtySwapBackend AND pageId restore appends [ImageRef ...] stub
        final swappedImg = _sampleImageRef('9');
        await blobStore.putBlob(
          contextId: contextId,
          item: MediaBlobWriteItem(
            ref: swappedImg,
            strippedBytes: Uint8List.fromList(<int>[7, 8, 9]),
          ),
        );
        final swapPcb = _createPcb(workspaceDir: tempRoot, sessionId: 'sess_swapped');
        swapPcb.memory.appendUserTurn(
          'Swapped user message',
          images: <ImageAttachmentRef>[swappedImg],
        );
        const summaryPageId = 'pg_0010';
        swapPcb.memory.historySegment.replaceTurnRangeWithSummary(
          0,
          0,
          const CanonicalSummaryTurn(
            summaryPageId: summaryPageId,
            swapBatchId: 'swp_99',
            text: '[SummaryPage pg_0010]',
          ),
        );
        final summaryPage = swapPcb.memory.pageTable.applyDirtySwapSummary(
          startTurnIndex: 0,
          endTurnIndexInclusive: 0,
          currentTurn: 1,
          swapBatchId: 'swp_99',
          summaryPageId: summaryPageId,
          pid: swapPcb.pid,
          summaryEstimatedTokens: 50,
        );
        await swapStore.writeBackTurnGroups(
          sessionId: swapPcb.memory.sessionId,
          pid: swapPcb.pid,
          swapBatchId: 'swp_99',
          summaryPageId: summaryPage.pageId,
          records: <DirtySwapRecord>[
            DirtySwapRecord(
              swapBatchId: 'swp_99',
              summaryPageId: summaryPage.pageId,
              pageId: 'pg_0001',
              sessionId: swapPcb.memory.sessionId,
              pid: swapPcb.pid,
              createdAtTurn: 1,
              turnType: 'user',
              content: 'Swapped user message',
              images: <ImageAttachmentRef>[swappedImg],
              originalTokens: 40,
              swappedAtUtc: DateTime.utc(2026, 12, 15, 8, 0, 0),
            ),
          ],
        );

        final mediaFromSwap = await invoke(
          <String, dynamic>{'mediaId': swappedImg.mediaId},
          targetPcb: swapPcb,
        );
        expect(mediaFromSwap.ok, isTrue);
        expect(
          swapPcb.memory.ephemeralSegment.pagedInImages.single.mediaId,
          swappedImg.mediaId,
        );

        final pageFromSwap = await invoke(
          <String, dynamic>{'pageId': summaryPage.pageId},
          targetPcb: swapPcb,
        );
        expect(pageFromSwap.ok, isTrue);
        final restoredText = pageFromSwap.value!['content'] as String;
        expect(restoredText, contains('Swapped user message'));
        expect(restoredText, contains('[ImageRef ${swappedImg.mediaId}:'));
      },
    );
  });
}
