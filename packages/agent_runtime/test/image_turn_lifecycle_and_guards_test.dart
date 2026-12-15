import 'dart:async';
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

/// Builds a minimal valid 1x1 RGB PNG byte sequence with optional payload tag bytes.
Uint8List _buildMinimalPngBytes({int seed = 1}) {
  final raw = Uint8List.fromList(<int>[
    // PNG signature
    0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
    // IHDR (13 bytes): 1x1, 8-bit RGB, compression=0, filter=0, interlace=0
    0x00, 0x00, 0x00, 0x0D,
    0x49, 0x48, 0x44, 0x52,
    0x00, 0x00, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x01,
    0x08, 0x02, 0x00, 0x00, 0x00,
    0x90, 0x77, 0x53, 0xDE,
    // IDAT (12 bytes): valid zlib stream for 1x1 RGB pixel
    0x00, 0x00, 0x00, 0x0C,
    0x49, 0x44, 0x41, 0x54,
    0x08, 0xD7, 0x63, (seed & 0xFF), 0x00, 0x00, 0x00, 0x00, 0x00, 0x05, 0x00, 0x01,
    0x00, 0x00, 0x00, 0x00, // placeholder CRC overwritten below
    // IEND
    0x00, 0x00, 0x00, 0x00,
    0x49, 0x45, 0x4E, 0x44,
    0xAE, 0x42, 0x60, 0x82,
  ]);
  // Compute IEEE 802.3 CRC-32 for IDAT chunk (type + data at offset 37..52).
  final crc = _crc32(raw.sublist(37, 53));
  final bd = ByteData.sublistView(raw);
  bd.setUint32(53, crc, Endian.big);
  return raw;
}

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final byte in data) {
    crc ^= byte;
    for (var i = 0; i < 8; i++) {
      if ((crc & 1) != 0) {
        crc = (crc >>> 1) ^ 0xEDB88320;
      } else {
        crc = crc >>> 1;
      }
    }
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

ImageAttachmentRef _makeImageRef(
  Uint8List bytes, {
  int width = 512,
  int height = 512,
  int? exifOrientation,
  String? caption,
}) {
  final digest = sha256.convert(bytes).toString();
  return ImageAttachmentRef(
    mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(digest),
    sha256: digest,
    mimeType: 'image/png',
    byteLength: bytes.length,
    width: width,
    height: height,
    exifOrientation: exifOrientation,
    caption: caption,
  );
}

class _CapturingLlmDriver implements LlmDriver {
  _CapturingLlmDriver(this._responder);

  @override
  LlmProviderId get providerId => LlmProviderId.openai;

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) _responder;

  final List<LlmChatRequest> capturedRequests = <LlmChatRequest>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    capturedRequests.add(request);
    final events = await _responder(request, cancelToken);
    for (final e in events) {
      if (cancelToken?.isCancelled ?? false) {
        return;
      }
      yield e;
    }
  }
}

class _AppendNoteHook extends BaseLlmHook {
  _AppendNoteHook(this.note);

  final String note;

  @override
  String get name => 'test_append_tail_note_hook';

  @override
  Future<LlmHookBeforeResult> beforeLlmRequest(LlmHookContext context) async {
    return LlmHookAppendTailNote(note);
  }
}

List<LlmStreamEvent> _doneText(String text, {int promptTokens = 500}) {
  return <LlmStreamEvent>[
    LlmTextDelta(text),
    LlmDoneEvent(
      LlmChatResponse(
        content: text,
        usage: LlmUsageTelemetry(
          promptTokens: promptTokens,
          completionTokens: 20,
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
  int promptTokens = 1200,
}) {
  return <LlmStreamEvent>[
    LlmToolCallEvent(
      LlmToolCallSpec(id: callId, name: name, arguments: args),
    ),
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
  group('WP-4 Plan-B Image Turn Lifecycle & 4 Contract Guards ([D-1703], [D-1706], [D-1712])', () {
    late Directory tempRoot;
    late String workspaceDir;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_lifecycle_');
      workspaceDir = p.join(tempRoot.path, 'workspace');
      Directory(workspaceDir).createSync(recursive: true);
      File(p.join(workspaceDir, 'hello.txt')).writeAsStringSync('hello world\n');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'Multi-step ReAct: Step 1 projects image with LlmHookAppendTailNote (Guard 1), '
      'commits stub + invalidates token anchor (Guard 3), Step 2 & Turn 2 keep prefix cache invariant',
      () async {
        final pngBytes = _buildMinimalPngBytes(seed: 11);
        final imgRef = _makeImageRef(pngBytes, width: 640, height: 480);
        const contextId = 'session:lifecycle_test_1';

        int? anchorObservedRightBeforeStep2;
        late KernelBootstrap bootstrap;

        final driver = _CapturingLlmDriver((req, _) async {
          if (req.prompt.messages.last.segmentIndex == 2 &&
              req.prompt.messages.last.images.isNotEmpty) {
            // Turn 1 Step 1: call a read-only tool
            return _doneToolCall(
              'tc_read_1',
              'sys_read_lines',
              const <String, dynamic>{
                'path': '/workspace/hello.txt',
                'startLine': 1,
                'endLine': 10,
              },
              promptTokens: 1500,
            );
          }
          if (req.turnIndex == 1) {
            // Turn 1 Step 2: check that token anchor was invalidated after Step 1 image commit
            anchorObservedRightBeforeStep2 =
                bootstrap.pcb.memory.lastActualPromptTokens;
            return _doneText('Step 2 final answer after tool.', promptTokens: 420);
          }
          return _doneText('Turn 2 answer.', promptTokens: 460);
        });

        bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: workspaceDir,
            sessionId: 'lifecycle_test_1',
            startupModel: 'openai/gpt-4o',
            envLoader: LlmEnvLoader(
              processEnvironment: const <String, String>{
                'OPENAI_API_KEY': 'sk-test-wp4',
              },
            ),
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.openai: driver,
            },
            llmHooks: <LlmHook>[
              _AppendNoteHook('[HookNote] preserve attached images'),
            ],
            sessionContextIdProvider: () => contextId,
          ),
        );
        addTearDown(bootstrap.dispose);

        // Persist blob via KernelBootstrap-wired FileMediaBlobStore
        final putRes = await bootstrap.mediaBlobStore.putBlob(
          contextId: contextId,
          item: MediaBlobWriteItem(ref: imgRef, strippedBytes: pngBytes),
        );
        expect(putRes.ok, isTrue);

        // Verify AgentTurnStartedEvent.withImages immutability & const compatibility (RV-001)
        const constEvent = AgentTurnStartedEvent(
          sessionId: 's1',
          turnIndex: 1,
          model: ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-4o',
          ),
          userInput: 'hi',
        );
        expect(constEvent.userImages, isEmpty);

        final startedEvents = <AgentTurnStartedEvent>[];
        final sub = bootstrap.leadAgent.events.listen((e) {
          if (e is AgentTurnStartedEvent) {
            startedEvents.add(e);
          }
        });
        addTearDown(sub.cancel);

        // Turn 1 with image
        final turn1 = await bootstrap.leadAgent.runTurn(
          userInput: 'Inspect this screenshot and read hello.txt',
          userImages: <ImageAttachmentRef>[imgRef],
        );
        expect(turn1.ok, isTrue, reason: '${turn1.error}');
        expect(turn1.steps, 2);
        expect(startedEvents, hasLength(1));
        expect(startedEvents.first.userImages, hasLength(1));
        expect(
          () => startedEvents.first.userImages.add(imgRef),
          throwsUnsupportedError,
        );

        // Guard 1: Step 1 Segment 2 retained image even with LlmHookAppendTailNote
        expect(driver.capturedRequests, hasLength(2));
        final step1Req = driver.capturedRequests[0];
        final step1Tail = step1Req.prompt.messages.last;
        expect(step1Tail.segmentIndex, 2);
        expect(step1Tail.content, contains('[HookNote] preserve attached images'));
        expect(step1Tail.images.map((e) => e.mediaId), <String>[imgRef.mediaId]);
        expect(step1Req.resolvedImages[imgRef.mediaId], equals(pngBytes));

        // Guard 3: anchor was invalidated right after Step 1 image commit
        expect(anchorObservedRightBeforeStep2, isNull);

        // Step 2: Segment 1 has [ImageRef ...] stub only (0 images), Segment 2 has 0 images
        final step2Req = driver.capturedRequests[1];
        expect(step2Req.hasImageInput, isFalse);
        expect(step2Req.resolvedImages, isEmpty);
        final step2UserMsg = step2Req.prompt.messages
            .firstWhere((m) => m.role == ProjectedRole.user && m.segmentIndex == 1);
        expect(step2UserMsg.images, isEmpty);
        expect(step2UserMsg.content, contains('[ImageRef ${imgRef.mediaId}:'));
        expect(
          step2UserMsg.content,
          contains('sys_mem_pagein({"mediaId":"${imgRef.mediaId}"})'),
        );

        // Turn 2 (text-only): past prefix (Segment 0 + Turn 1 User/Assistant/Tool) is identical
        final turn2 = await bootstrap.leadAgent.runTurn(
          userInput: 'Follow-up text question',
        );
        expect(turn2.ok, isTrue);
        expect(driver.capturedRequests, hasLength(3));
        final turn2Req = driver.capturedRequests[2];
        expect(turn2Req.hasImageInput, isFalse);
        expect(turn2Req.resolvedImages, isEmpty);

        // Compare prefix messages 0..3 between Step 2 and Turn 2 (KV Prefix Cache invariant)
        for (var i = 0; i < step2Req.prompt.messages.length; i++) {
          final mStep2 = step2Req.prompt.messages[i];
          if (mStep2.segmentIndex == 2) {
            continue;
          }
          final mTurn2 = turn2Req.prompt.messages[i];
          expect(mTurn2.role, mStep2.role);
          expect(mTurn2.content, mStep2.content);
          expect(mTurn2.images, isEmpty);
        }
      },
    );

    test(
      'Image-only turn (userInput == "") with exifOrientation: 6 and pendingPageDelta (Guard 2 Case A)',
      () async {
        final pngBytes = _buildMinimalPngBytes(seed: 22);
        final imgRef = _makeImageRef(
          pngBytes,
          width: 800,
          height: 600,
          exifOrientation: 6,
        );
        const contextId = 'session:img_only_case_a';

        final driver = _CapturingLlmDriver((req, _) async {
          return _doneText('Observed rotated image.');
        });

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: workspaceDir,
            sessionId: 'img_only_case_a',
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

        // Seed a Clean Page that becomes stale on disk so pendingPageDelta fires on the image-only turn.
        final helloFile = File(p.join(workspaceDir, 'hello.txt'));
        final initialSha = sha256.convert(helloFile.readAsBytesSync()).toString();
        bootstrap.pcb.memory.appendUserTurn('read hello');
        bootstrap.pcb.memory.appendAssistantTurn(
          CanonicalAssistantTurn(
            originProvider: 'openai',
            originModel: 'gpt-4o',
            content: '',
            toolCalls: <CanonicalToolCall>[
              CanonicalToolCall(
                canonicalCallId: 'sc_0001',
                name: 'sys_read_lines',
                arguments: const <String, dynamic>{
                  'path': '/workspace/hello.txt',
                  'startLine': 1,
                  'endLine': 10,
                },
              ),
            ],
          ),
        );
        bootstrap.pcb.memory.appendToolResultTurn(
          const CanonicalToolResultTurn(
            canonicalCallId: 'sc_0001',
            toolName: 'sys_read_lines',
            content: '{"content":"hello world\\n"}',
            isError: false,
          ),
          cleanSource: CleanPageSourceMeta(
            sourceKind: CleanSourceKind.workspaceFile,
            syscallName: 'sys_read_lines',
            replayArgs: const <String, dynamic>{
              'path': '/workspace/hello.txt',
              'startLine': 1,
              'endLine': 10,
            },
            virtualPath: '/workspace/hello.txt',
            startLine: 1,
            endLine: 10,
            readSha256: initialSha,
          ),
        );
        // Mutate file on disk to trigger stale Clean Page delta
        helloFile.writeAsStringSync('hello world mutated!\n');

        final turnRes = await bootstrap.leadAgent.runTurn(
          userInput: '',
          userImages: <ImageAttachmentRef>[imgRef],
        );
        expect(turnRes.ok, isTrue);
        expect(driver.capturedRequests, hasLength(1));

        final step1Req = driver.capturedRequests.first;
        final tail = step1Req.prompt.messages.last;
        expect(tail.segmentIndex, 2);
        expect(tail.images.map((e) => e.mediaId), <String>[imgRef.mediaId]);
        // Guard 2 Case A: pendingPageDelta merged into Segment 2 + EXIF ImageNote present
        expect(tail.content, contains('[Context Page Directory'));
        expect(
          tail.content,
          contains('[ImageNote ${imgRef.mediaId}: EXIF Orientation=6'),
        );

        // Verify Segment 1 committed CanonicalUserTurn projects exif_orientation: 6
        final committedUserTurn = bootstrap.pcb.memory.historySegment.turns
            .whereType<CanonicalUserTurn>()
            .last;
        expect(committedUserTurn.images, hasLength(1));
        final rendered = CanonicalIrProjector.renderUserTurnContent(committedUserTurn);
        expect(rendered, contains('exif_orientation: 6'));
        expect(rendered.startsWith('\n'), isFalse);
      },
    );

    test(
      'Guard 4: Step 1 LLM failure and cancellation unconditionally clear ephemeral image slots (0 leak to next turn)',
      () async {
        final pngBytes = _buildMinimalPngBytes(seed: 33);
        final imgRef = _makeImageRef(pngBytes);
        const contextId = 'session:guard4_test';

        var failNext = true;
        final driver = _CapturingLlmDriver((req, _) async {
          if (failNext) {
            failNext = false;
            throw const LlmDriverException(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'SIMULATED_STEP1_ERROR',
                message: 'Simulated failure on Step 1',
                recoverable: false,
              ),
            );
          }
          return _doneText('Clean text-only reply.');
        });

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: workspaceDir,
            sessionId: 'guard4_test',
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

        // 1. Failed Step 1 with image
        final failedTurn = await bootstrap.leadAgent.runTurn(
          userInput: 'This fails on Step 1',
          userImages: <ImageAttachmentRef>[imgRef],
        );
        expect(failedTurn.ok, isFalse);
        expect(bootstrap.pcb.memory.ephemeralSegment.currentUserImages, isEmpty);
        expect(bootstrap.pcb.memory.ephemeralSegment.pagedInImages, isEmpty);
        expect(bootstrap.pcb.memory.ephemeralSegment.currentUserInput, isNull);
        expect(bootstrap.pcb.memory.ephemeralSegment.dynamicContextSummary, isNull);

        // 2. Subsequent text-only turn must receive ZERO leaked images
        final cleanTurn = await bootstrap.leadAgent.runTurn(
          userInput: 'Plain text turn after failure',
        );
        expect(cleanTurn.ok, isTrue);
        expect(driver.capturedRequests, hasLength(2));
        expect(driver.capturedRequests[1].hasImageInput, isFalse);
        expect(driver.capturedRequests[1].resolvedImages, isEmpty);

        // 3. Pre-cancelled turn also leaves ephemeral slots empty
        final cancelSource = CancellationTokenSource()..cancel('user_cancel');
        final cancelledTurn = await bootstrap.leadAgent.runTurn(
          userInput: 'Cancelled turn',
          userImages: <ImageAttachmentRef>[imgRef],
          cancelToken: cancelSource.token,
        );
        expect(cancelledTurn.ok, isFalse);
        expect(cancelledTurn.stopReason, StopReason.cancelled);
        expect(bootstrap.pcb.memory.ephemeralSegment.currentUserImages, isEmpty);
        expect(bootstrap.pcb.memory.ephemeralSegment.pagedInImages, isEmpty);
      },
    );

    test(
      'KernelBootstrap wires VisionCapabilityResolver so known non-vision model fails fast with EINVAL: VISION_NOT_SUPPORTED (0 LLM calls)',
      () async {
        final pngBytes = _buildMinimalPngBytes(seed: 44);
        final imgRef = _makeImageRef(pngBytes);
        const contextId = 'session:vision_preflight_test';

        final driver = _CapturingLlmDriver((req, _) async {
          return _doneText('Should never be called');
        });

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: workspaceDir,
            sessionId: 'vision_preflight_test',
            startupModel: 'openai/gpt-3.5-turbo',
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

        final res = await bootstrap.leadAgent.runTurn(
          userInput: 'Describe this image',
          userImages: <ImageAttachmentRef>[imgRef],
        );
        expect(res.ok, isFalse);
        expect(res.error?.code, SyscallErrorCode.einval);
        expect(res.error?.reason, 'VISION_NOT_SUPPORTED');
        expect(driver.capturedRequests, isEmpty);
        // Guard 4 cleared ephemeral images after preflight failure
        expect(bootstrap.pcb.memory.ephemeralSegment.currentUserImages, isEmpty);
      },
    );

    test(
      'TaskBoundTurnRunner and ActorSessionManager propagate userImages end-to-end',
      () async {
        final pngBytes = _buildMinimalPngBytes(seed: 55);
        final imgRef = _makeImageRef(pngBytes);

        final driver = _CapturingLlmDriver((req, _) async {
          return _doneText('Seen via TaskBoundTurnRunner');
        });

        final providerQueue = ProviderExecutionQueue();
        final repoLockRegistry = JjRepositoryLockRegistry();
        final actorManager = ActorSessionManager(
          providerQueue: providerQueue,
          repoLockRegistry: repoLockRegistry,
          jobScheduler: BackgroundJobScheduler(
            providerQueue: providerQueue,
            repoLockRegistry: repoLockRegistry,
          ),
          defaultCustomizeConfig: (base) => base.copyWith(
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
          contextId: 'chat:direct:mode_a',
        );
        expect(openRes.ok, isTrue);
        final session = openRes.value!.session;

        // Store blob under session's contextId
        final putRes = await session.bootstrap.mediaBlobStore.putBlob(
          contextId: session.sessionKey.contextId,
          item: MediaBlobWriteItem(ref: imgRef, strippedBytes: pngBytes),
        );
        expect(putRes.ok, isTrue);

        final runner = TaskBoundTurnRunner(actorManager: actorManager);
        final runRes = await runner.runTurn(
          session: session,
          userInput: 'Check via runner',
          userImages: <ImageAttachmentRef>[imgRef],
        );
        expect(runRes.ok, isTrue);
        expect(runRes.value!.execution.turnResult.ok, isTrue);
        expect(driver.capturedRequests, hasLength(1));
        expect(driver.capturedRequests.first.resolvedImages[imgRef.mediaId], equals(pngBytes));

        // Verify audit log contains 0 bytes of base64 payload
        final b64 = base64Encode(pngBytes);
        final llmIoFile = File(
          p.join(workspaceDir, '.agent_os', 'audit', '${session.sessionId}_llm_io.jsonl'),
        );
        if (llmIoFile.existsSync()) {
          expect(llmIoFile.readAsStringSync(), isNot(contains(b64)));
        }
      },
    );
  });
}
