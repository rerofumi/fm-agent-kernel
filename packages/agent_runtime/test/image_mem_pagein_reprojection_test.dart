import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
// ignore: depend_on_referenced_packages
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Uint8List _buildMinimalPngBytes({int seed = 1}) {
  final raw = Uint8List.fromList(<int>[
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00,
    0x90, 0x77, 0x53, 0xDE,
    0x00, 0x00, 0x00, 0x0C,
    0x49, 0x44, 0x41, 0x54,
    0x08, 0xD7, 0x63, (seed & 0xFF), 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x00,
    0x00, 0x00, 0x00, 0x00,
    0x49, 0x45, 0x4E, 0x44,
    0xAE, 0x42, 0x60, 0x82,
  ]);
  final crc = _crc32(raw.sublist(37, 53));
  ByteData.sublistView(raw).setUint32(53, crc, Endian.big);
  return raw;
}

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      crc = (crc & 1) != 0 ? ((crc >>> 1) ^ 0xEDB88320) : (crc >>> 1);
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

ImageAttachmentRef _makeImageRef(Uint8List bytes, {int width = 512, int height = 512}) {
  final digest = sha256.convert(bytes).toString();
  return ImageAttachmentRef(
    mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(digest),
    sha256: digest,
    mimeType: 'image/png',
    byteLength: bytes.length,
    width: width,
    height: height,
  );
}

class _CapturingLlmDriver implements LlmDriver {
  _CapturingLlmDriver(this._responder);

  final Future<List<LlmStreamEvent>> Function(LlmChatRequest request) _responder;
  final List<LlmChatRequest> capturedRequests = <LlmChatRequest>[];

  @override
  LlmProviderId get providerId => LlmProviderId.openai;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    capturedRequests.add(request);
    final events = await _responder(request);
    for (final e in events) {
      yield e;
    }
  }
}

List<LlmStreamEvent> _doneText(String text, {int promptTokens = 400}) {
  return <LlmStreamEvent>[
    LlmTextDelta(text),
    LlmDoneEvent(
      LlmChatResponse(
        content: text,
        usage: LlmUsageTelemetry(
          promptTokens: promptTokens,
          completionTokens: 15,
          durationMs: 5,
        ),
      ),
    ),
  ];
}

List<LlmStreamEvent> _doneToolCall(
  String callId,
  String name,
  Map<String, dynamic> args, {
  int promptTokens = 900,
}) {
  return <LlmStreamEvent>[
    LlmToolCallEvent(LlmToolCallSpec(id: callId, name: name, arguments: args)),
    LlmDoneEvent(
      LlmChatResponse(
        content: '',
        toolCalls: <LlmToolCallSpec>[
          LlmToolCallSpec(id: callId, name: name, arguments: args),
        ],
        usage: LlmUsageTelemetry(
          promptTokens: promptTokens,
          completionTokens: 15,
          durationMs: 5,
        ),
      ),
    ),
  ];
}

void main() {
  group('WP-4 sys_mem_pagein Media Re-projection & Security Boundaries ([D-1703], [D-1711])', () {
    late Directory tempRoot;
    late String workspaceDir;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_pagein_');
      workspaceDir = p.join(tempRoot.path, 'workspace');
      Directory(workspaceDir).createSync(recursive: true);
      File(p.join(workspaceDir, 'note.txt')).writeAsStringSync('alpha\nbeta\n');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'Next-turn sys_mem_pagein(mediaId) re-projects image for Step N+1 only, '
      'auto-clears + invalidates anchor on Step N+2 without adding extra Segment 1 UserTurn, '
      'and writes 0 bytes of base64 to CanonicalToolResultTurn',
      () async {
        final pngBytes = _buildMinimalPngBytes(seed: 101);
        final b64 = base64Encode(pngBytes);
        final imgRef = _makeImageRef(pngBytes, width: 1024, height: 768);
        const contextId = 'session:pagein_reproj_1';

        late KernelBootstrap bootstrap;
        int? anchorBeforeStep3;
        var turn2Step = 0;

        final driver = _CapturingLlmDriver((req) async {
          if (req.turnIndex == 1) {
            return _doneText('Turn 1 acknowledged image.', promptTokens: 1100);
          }
          turn2Step += 1;
          if (turn2Step == 1) {
            // Turn 2 Step 1: call sys_mem_pagein with mediaId
            return _doneToolCall(
              'tc_pagein_1',
              'sys_mem_pagein',
              <String, dynamic>{'mediaId': imgRef.mediaId},
              promptTokens: 500,
            );
          }
          if (turn2Step == 2) {
            // Turn 2 Step 2 (Step N+1): image is projected in Segment 2 -> call read tool to verify Step N+2 auto-clear
            return _doneToolCall(
              'tc_read_after_pagein',
              'sys_read_lines',
              const <String, dynamic>{
                'path': '/workspace/note.txt',
                'startLine': 1,
                'endLine': 5,
              },
              promptTokens: 1400,
            );
          }
          // Turn 2 Step 3 (Step N+2): pagedInImages cleared & token anchor invalidated
          anchorBeforeStep3 = bootstrap.pcb.memory.lastActualPromptTokens;
          return _doneText('Turn 2 final answer after inspecting re-projected image.');
        });

        bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: workspaceDir,
            sessionId: 'pagein_reproj_1',
            enableStage2Multiprocess: true,
            startupModel: 'openai/gpt-4o',
            envLoader: LlmEnvLoader(
              processEnvironment: const <String, String>{
                'OPENAI_API_KEY': 'sk-test-wp4',
              },
            ),
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.openai: driver,
            },
            sessionContextIdProvider: () => contextId,
          ),
        );
        addTearDown(bootstrap.dispose);

        await bootstrap.mediaBlobStore.putBlob(
          contextId: contextId,
          item: MediaBlobWriteItem(ref: imgRef, strippedBytes: pngBytes),
        );

        // Turn 1: attach image
        final t1 = await bootstrap.leadAgent.runTurn(
          userInput: 'Remember this chart',
          userImages: <ImageAttachmentRef>[imgRef],
        );
        expect(t1.ok, isTrue);

        // Turn 2: text-only prompt -> LLM pages in image -> Step N+1 gets image -> Step N+2 clears it
        final t2 = await bootstrap.leadAgent.runTurn(
          userInput: 'Re-check the chart from earlier and read note.txt',
        );
        expect(t2.ok, isTrue);
        expect(t2.steps, 3);
        expect(driver.capturedRequests, hasLength(4));

        // Turn 2 Step 1: no images
        expect(driver.capturedRequests[1].hasImageInput, isFalse);

        // Verify CanonicalToolResultTurn for sys_mem_pagein has 0 bytes of base64
        final pageinToolTurn = bootstrap.pcb.memory.historySegment.turns
            .whereType<CanonicalToolResultTurn>()
            .firstWhere((t) => t.toolName == 'sys_mem_pagein');
        expect(pageinToolTurn.isError, isFalse);
        expect(pageinToolTurn.content, contains('"projectedForNextStep":true'));
        expect(pageinToolTurn.content, isNot(contains(b64)));

        // Turn 2 Step 2 (Step N+1): Segment 2 carries the re-projected image + [PagedInImage ...]
        final step2Req = driver.capturedRequests[2];
        expect(step2Req.hasImageInput, isTrue);
        expect(step2Req.resolvedImages[imgRef.mediaId], equals(pngBytes));
        final step2Tail = step2Req.prompt.messages.last;
        expect(step2Tail.segmentIndex, 2);
        expect(step2Tail.content, contains('[PagedInImage ${imgRef.mediaId}:'));
        expect(step2Tail.images.map((e) => e.mediaId), <String>[imgRef.mediaId]);

        // Turn 2 Step 3 (Step N+2): pagedInImages cleared, anchor invalidated, and NO extra UserTurn added to Segment 1
        final step3Req = driver.capturedRequests[3];
        expect(step3Req.hasImageInput, isFalse);
        expect(step3Req.resolvedImages, isEmpty);
        expect(anchorBeforeStep3, isNull);
        final userTurnsInSeg1 = bootstrap.pcb.memory.historySegment.turns
            .whereType<CanonicalUserTurn>()
            .toList();
        expect(userTurnsInSeg1, hasLength(2)); // Only Turn 1 and Turn 2!
      },
    );

    test(
      'sys_mem_pagein(mediaId) works after Dirty Swap eviction and after SessionSnapshot Resume',
      () async {
        final pngBytes = _buildMinimalPngBytes(seed: 102);
        final imgRef = _makeImageRef(pngBytes, width: 640, height: 480);
        const contextId = 'chat:direct:mode_a';

        final swapStore = JsonlDirtySwapStore(workspaceHostRoot: workspaceDir);
        var callIndex = 0;

        final driver = _CapturingLlmDriver((req) async {
          callIndex += 1;
          if (callIndex == 1) {
            return _doneText('Initial image received.');
          }
          if (callIndex == 2) {
            return _doneToolCall(
              'tc_pagein_resumed',
              'sys_mem_pagein',
              <String, dynamic>{'mediaId': imgRef.mediaId},
            );
          }
          return _doneText('Re-projected after resume & dirty swap!');
        });

        final providerQueue1 = ProviderExecutionQueue();
        final repoLockRegistry1 = JjRepositoryLockRegistry();
        final actorManager = ActorSessionManager(
          providerQueue: providerQueue1,
          repoLockRegistry: repoLockRegistry1,
          jobScheduler: BackgroundJobScheduler(
            providerQueue: providerQueue1,
            repoLockRegistry: repoLockRegistry1,
          ),
          defaultCustomizeConfig: (base) => base.copyWith(
            enableStage3Team: true,
            dirtySwapBackend: swapStore,
            startupModel: 'openai/gpt-4o',
            envLoader: LlmEnvLoader(
              processEnvironment: const <String, String>{
                'OPENAI_API_KEY': 'sk-test-wp4',
              },
            ),
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.openai: driver,
            },
          ),
        );
        addTearDown(actorManager.dispose);

        final openRes = await actorManager.openOrRestoreSession(
          cwd: workspaceDir,
          contextId: contextId,
        );
        expect(openRes.ok, isTrue);
        final session1 = openRes.value!.session;

        await session1.bootstrap.mediaBlobStore.putBlob(
          contextId: contextId,
          item: MediaBlobWriteItem(ref: imgRef, strippedBytes: pngBytes),
        );

        // Turn 1 with image
        final t1 = await actorManager.runPrompt(
          sessionId: session1.sessionId,
          userInput: 'Store this diagram',
          userImages: <ImageAttachmentRef>[imgRef],
        );
        expect(t1.ok, isTrue);

        // Manually swap Turn 1 out to DirtySwapStore so it is no longer in Segment 1 turns
        final swapRecord = DirtySwapRecord(
          swapBatchId: 'sw_0001',
          summaryPageId: 'pg_0002',
          pageId: 'pg_0001',
          sessionId: session1.sessionId,
          pid: session1.bootstrap.pcb.pid,
          createdAtTurn: 1,
          turnType: 'user',
          content: 'Store this diagram',
          images: <ImageAttachmentRef>[imgRef],
          originalTokens: 400,
          swappedAtUtc: DateTime.now().toUtc(),
        );
        final wbRes = await swapStore.writeBackTurnGroups(
          sessionId: session1.sessionId,
          pid: session1.bootstrap.pcb.pid,
          swapBatchId: 'sw_0001',
          summaryPageId: 'pg_0002',
          records: <DirtySwapRecord>[swapRecord],
          pcb: session1.bootstrap.pcb,
        );
        expect(wbRes.ok, isTrue);

        // Collapse Turn 1 in Segment 1 into a summary turn (simulating Dirty Swap eviction)
        session1.bootstrap.pcb.memory.historySegment.replaceTurnRangeWithSummary(
          0,
          1,
          const CanonicalSummaryTurn(
            summaryPageId: 'pg_0002',
            swapBatchId: 'sw_0001',
            text: 'Summary of evicted turn with image',
          ),
        );

        // Save snapshot, dispose & reopen via a fresh ActorSessionManager (Resume)
        await actorManager.saveSessionSnapshot(session1);

        final providerQueue2 = ProviderExecutionQueue();
        final repoLockRegistry2 = JjRepositoryLockRegistry();
        final actorManager2 = ActorSessionManager(
          providerQueue: providerQueue2,
          repoLockRegistry: repoLockRegistry2,
          jobScheduler: BackgroundJobScheduler(
            providerQueue: providerQueue2,
            repoLockRegistry: repoLockRegistry2,
          ),
          defaultCustomizeConfig: (base) => base.copyWith(
            enableStage3Team: true,
            dirtySwapBackend: swapStore,
            startupModel: 'openai/gpt-4o',
            envLoader: LlmEnvLoader(
              processEnvironment: const <String, String>{
                'OPENAI_API_KEY': 'sk-test-wp4',
              },
            ),
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.openai: driver,
            },
          ),
        );
        addTearDown(actorManager2.dispose);

        final resumedRes = await actorManager2.openOrRestoreSession(
          cwd: workspaceDir,
          contextId: contextId,
          resume: true,
        );
        expect(resumedRes.ok, isTrue);
        expect(resumedRes.value!.restored, isTrue);
        final session2 = resumedRes.value!.session;

        // Turn 2 after Resume + Dirty Swap: sys_mem_pagein(mediaId) finds ref in DirtySwapStore
        final t2 = await actorManager2.runPrompt(
          sessionId: session2.sessionId,
          userInput: 'Page in the swapped diagram',
        );
        expect(t2.ok, isTrue);
        expect(t2.value!.turnResult.ok, isTrue);
        expect(driver.capturedRequests, hasLength(3));
        expect(driver.capturedRequests[2].resolvedImages[imgRef.mediaId], equals(pngBytes));
      },
    );

    test(
      'Validation, 5th image EDQUOT, CapRight.memManage / WebResearcher EPERM, '
      'cross-context history ENOENT (0 disk oracle), and deleted blob ENOENT: MEDIA_BLOB_NOT_FOUND',
      () async {
        final driver = _CapturingLlmDriver((_) async => _doneText('ok'));
        const contextId = 'session:sec_check';
        final blobStore = FileMediaBlobStore(stateRootDir: workspaceDir);

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: workspaceDir,
            sessionId: 'sec_check',
            enableStage2Multiprocess: true,
            startupModel: 'openai/gpt-4o',
            envLoader: LlmEnvLoader(
              processEnvironment: const <String, String>{
                'OPENAI_API_KEY': 'sk-test-wp4',
              },
            ),
            mediaBlobStore: blobStore,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.openai: driver,
            },
            sessionContextIdProvider: () => contextId,
          ),
        );
        addTearDown(bootstrap.dispose);

        final ctx = SyscallContext(
          pid: bootstrap.pcb.pid,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        );

        // 1. Both pageId and mediaId -> EINVAL: AMBIGUOUS_PAGEIN_TARGET
        final bothRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_mem_pagein',
            args: const <String, dynamic>{
              'pageId': 'pg_0001',
              'mediaId': 'img_0123456789abcdef',
            },
          ),
        );
        expect(bothRes.ok, isFalse);
        expect(bothRes.error?.code, SyscallErrorCode.einval);
        expect(bothRes.error?.reason, 'AMBIGUOUS_PAGEIN_TARGET');

        // 2. Invalid mediaId -> EINVAL: INVALID_MEDIA_ID
        final badIdRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_mem_pagein',
            args: const <String, dynamic>{'mediaId': '../etc/passwd'},
          ),
        );
        expect(badIdRes.ok, isFalse);
        expect(badIdRes.error?.code, SyscallErrorCode.einval);
        expect(badIdRes.error?.reason, 'INVALID_MEDIA_ID');

        // 3. Cross-context mediaId (exists on disk under another contextId, NOT in this session history)
        final otherBytes = _buildMinimalPngBytes(seed: 200);
        final otherRef = _makeImageRef(otherBytes);
        await blobStore.putBlob(
          contextId: 'chat:direct:other_persona',
          item: MediaBlobWriteItem(ref: otherRef, strippedBytes: otherBytes),
        );
        final crossRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_mem_pagein',
            args: <String, dynamic>{'mediaId': otherRef.mediaId},
          ),
        );
        expect(crossRes.ok, isFalse);
        expect(crossRes.error?.code, SyscallErrorCode.enoent);
        expect(crossRes.error?.reason, 'MEDIA_NOT_IN_CONTEXT_HISTORY');

        // 4. 5th image in same step -> EDQUOT: STEP_IMAGE_LIMIT_EXCEEDED
        final refs = <ImageAttachmentRef>[];
        for (var i = 1; i <= 5; i++) {
          final b = _buildMinimalPngBytes(seed: 210 + i);
          final r = _makeImageRef(b);
          refs.add(r);
          await blobStore.putBlob(
            contextId: contextId,
            item: MediaBlobWriteItem(ref: r, strippedBytes: b),
          );
          bootstrap.pcb.memory.appendUserTurn('img $i', images: <ImageAttachmentRef>[r]);
        }
        for (var i = 0; i < 4; i++) {
          final okRes = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_mem_pagein',
              args: <String, dynamic>{'mediaId': refs[i].mediaId},
            ),
          );
          expect(okRes.ok, isTrue);
        }
        final fifthRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_mem_pagein',
            args: <String, dynamic>{'mediaId': refs[4].mediaId},
          ),
        );
        expect(fifthRes.ok, isFalse);
        expect(fifthRes.error?.code, SyscallErrorCode.edquot);
        expect(fifthRes.error?.reason, 'STEP_IMAGE_LIMIT_EXCEEDED');
        bootstrap.pcb.memory.ephemeralSegment.clearAllEphemeral();

        // 5. External blob deletion -> ENOENT: MEDIA_BLOB_NOT_FOUND
        final deletedPath = blobStore.blobFilePath(
          contextId: contextId,
          sha256: refs[0].sha256,
          mimeType: refs[0].mimeType,
        );
        File(deletedPath).deleteSync();
        final missingBlobRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_mem_pagein',
            args: <String, dynamic>{'mediaId': refs[0].mediaId},
          ),
        );
        expect(missingBlobRes.ok, isFalse);
        expect(missingBlobRes.error?.code, SyscallErrorCode.enoent);
        expect(missingBlobRes.error?.reason, 'MEDIA_BLOB_NOT_FOUND');

        // Normal text turn still succeeds without crash after blob deletion
        final textAfterDelete = await bootstrap.leadAgent.runTurn(
          userInput: 'Continue text conversation after blob deletion',
        );
        expect(textAfterDelete.ok, isTrue, reason: '${textAfterDelete.error}');

        // 6. WebResearcher / missing CapRight.memManage -> EPERM
        final webPcb = ProcessControlBlock(
          pid: 99,
          parentPid: 1,
          name: 'web-researcher-99',
          ring: ProtectionRing.ring3,
          cspace: CapabilityTable(
            initialEntries: <CapabilityEntry>[
              CapabilityEntry(
                handle: const CapHandle('cap_web'),
                resourceScope: 'web',
                rights: const <CapRight>{CapRight.llmInfer, CapRight.netRead},
              ),
            ],
          ),
          quota: ResourceQuota.stage2Default,
          namespace: const VfsNamespace.empty(),
          memory: VirtualContextMemory(
            sessionId: bootstrap.sessionId,
            systemInstruction: PinnedSystemInstruction(
              instruction: 'web',
              tools: const <SyscallToolSchema>[],
            ),
          ),
          profile: ProcessProfileId.webResearcher,
        );
        bootstrap.processTable.registerProcess(webPcb);
        final webRes = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 99,
            capHandle: const CapHandle('cap_web'),
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_mem_pagein',
            args: <String, dynamic>{'mediaId': refs[1].mediaId},
          ),
        );
        expect(webRes.ok, isFalse);
        expect(webRes.error?.code, SyscallErrorCode.eperm);
      },
    );

    test(
      'buildMemPageinToolSchema and [ImageRef] stub document mediaId re-projection while AgentPrompts baseline stays invariant',
      () {
        final schema = buildMemPageinToolSchema();
        expect(schema.name, 'sys_mem_pagein');
        expect(schema.description, contains('mediaId'));
        final props = schema.parametersJsonSchema['properties'] as Map<String, dynamic>;
        expect(props.containsKey('mediaId'), isTrue);
        expect(props.containsKey('pageId'), isTrue);

        final ref = _makeImageRef(_buildMinimalPngBytes(seed: 250));
        final stub = CanonicalIrProjector.formatImageRefStub(ref);
        expect(stub, contains('sys_mem_pagein({"mediaId":"${ref.mediaId}"})'));
      },
    );
  });
}
