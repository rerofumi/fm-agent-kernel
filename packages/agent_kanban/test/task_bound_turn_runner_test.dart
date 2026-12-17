import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart' hide BoardActorType, BoardCardState, BoardIntegrationStatus;
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BoardActorType, BoardCardState, BoardCoordinator, BoardIntegrationStatus, StackedTaskManager, TaskBoundTurnRunner;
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

void main() {
  group('TaskBoundTurnRunner image propagation ([D-1703])', () {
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
