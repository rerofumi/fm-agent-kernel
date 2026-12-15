import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

SessionSnapshotHeader _buildHeader(Directory root, SessionKey key) {
  return SessionSnapshotHeader(
    savedAtUtc: '2026-12-15T08:00:00.000Z',
    sessionId: 'sess_img_1',
    sessionUuid: '11111111-2222-4333-8444-555555555555',
    sessionKey: key,
    modeId: 'code',
    executionRoots: ExecutionRoots(
      agentHomeDir: root.path,
      personaId: key.personaId,
      personaDir: p.join(root.path, 'profiles', key.personaId),
      targetWorkspaceDir: p.join(root.path, 'repo'),
      isTargetDerivedFromAgentHome: false,
    ),
    workspaceBinding: SessionWorkspaceBinding(
      jjWorkspaceName: 'default',
      jjWorkspaceRoot: p.join(root.path, 'repo'),
    ),
    jjTxContext: JjTxContext(
      state: TxState.active,
      baseOpId: 'op_1',
      parentChangeId: 'chg_1',
      workingChangeId: 'chg_2',
      currentOpId: 'op_2',
      anchorWorkingChangeId: 'chg_2',
    ),
    counters: const SessionSnapshotCounters(
      leadTurnCounter: 1,
      canonicalCallSeq: 1,
      memoryCurrentTurnNumber: 1,
      pageNextHistorySeq: 2,
      pageNextSwapSeq: 1,
      swappedDirtyPagesTotal: 0,
      syscallGateSeqCounter: 1,
    ),
    modelState: const SessionModelState(sessionSelectedModel: 'openai/gpt-4o'),
    quotaUsage: QuotaConsumption(
      totalSyscallsExecuted: 1,
      totalTokensUsed: 100,
      costMicroUsdUsed: 10,
      startedAtUtc: DateTime.utc(2026, 12, 15, 8, 0, 0),
    ),
    suspendState: const SessionSuspendState(suspended: false),
  );
}

void main() {
  group('SessionSnapshotStore & ChatTimelineStore image compat ([D-1708], [D-1710], REQ-01, REQ-05)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_snap_img_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'preserves schemaVersion == 1 legacy snapshot compatibility and omits images key when empty',
      () async {
        final store = SessionSnapshotStore(stateRootDir: tempRoot.path);
        final key = SessionKey(personaId: 'kurumi', contextId: 'chat:direct:kurumi');
        final header = _buildHeader(tempRoot, key);

        // Save text-only snapshot and verify `'images'` key is omitted from JSONL
        final snap = SessionSnapshot(
          header: header,
          turns: const <CanonicalTurn>[
            CanonicalUserTurn(text: 'Hello legacy world'),
          ],
          pages: const <ContextPage>[],
        );
        final path = await store.save(snap);
        final lines = File(path).readAsLinesSync();
        expect(lines.length, 2);
        final decodedTurn = jsonDecode(lines[1]) as Map<String, dynamic>;
        expect(decodedTurn.containsKey('images'), isFalse);

        final loaded = await store.loadBySessionKey(key);
        expect(loaded.ok, isTrue);
        expect(loaded.value!.header.schemaVersion, 1);
        final userTurn = loaded.value!.turns.single as CanonicalUserTurn;
        expect(userTurn.text, 'Hello legacy world');
        expect(userTurn.images, isEmpty);
      },
    );

    test(
      'preserves structured sha256/mediaId even when short secret overlaps hex substring, redacting only caption',
      () async {
        // Intentionally register a short hex secret that appears inside sha256 & mediaId
        const sha = '0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef';
        final redactor = SecretRedactor(
          initialSecrets: const <String>['01234567', 'sk-secret-api-key-999'],
        );
        final ref = ImageAttachmentRef(
          mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
          sha256: sha,
          mimeType: 'image/png',
          byteLength: 4096,
          width: 640,
          height: 480,
          caption: 'API key sk-secret-api-key-999 and hex 01234567',
          exifOrientation: 6,
        );

        final store = SessionSnapshotStore(
          stateRootDir: tempRoot.path,
          defaultRedactor: redactor,
        );
        final key = SessionKey(personaId: 'kurumi', contextId: 'chat:direct:kurumi');
        final snap = SessionSnapshot(
          header: _buildHeader(tempRoot, key),
          turns: <CanonicalTurn>[
            CanonicalUserTurn.withImages(
              text: 'Check this screenshot with sk-secret-api-key-999',
              images: <ImageAttachmentRef>[ref],
            ),
          ],
          pages: const <ContextPage>[],
        );

        await store.save(snap);
        final loaded = await store.loadBySessionKey(key);
        expect(loaded.ok, isTrue);

        final loadedTurn = loaded.value!.turns.single as CanonicalUserTurn;
        expect(loadedTurn.text, contains('<REDACTED>'));
        expect(loadedTurn.text, isNot(contains('sk-secret-api-key-999')));
        expect(loadedTurn.images.length, 1);

        final loadedImg = loadedTurn.images.single;
        expect(loadedImg.sha256, sha);
        expect(loadedImg.mediaId, 'img_0123456789abcdef');
        expect(loadedImg.width, 640);
        expect(loadedImg.height, 480);
        expect(loadedImg.exifOrientation, 6);
        expect(loadedImg.caption, contains('<REDACTED>'));
        expect(loadedImg.caption, isNot(contains('sk-secret-api-key-999')));
        expect(loadedImg.caption, isNot(contains('01234567')));
      },
    );

    test(
      'ChatTimelineStore preserves metadata.images structured fields while redacting caption and other fields',
      () async {
        const sha = 'abcdef0123456789abcdef0123456789abcdef0123456789abcdef0123456789';
        final redactor = SecretRedactor(
          initialSecrets: const <String>['abcdef01', 'sk-timeline-secret'],
        );
        final ref = ImageAttachmentRef(
          mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
          sha256: sha,
          mimeType: 'image/webp',
          byteLength: 2048,
          width: 320,
          height: 240,
          caption: 'Secret sk-timeline-secret',
        );

        final timeline = ChatTimelineStore(
          stateRootDir: tempRoot.path,
          redactor: redactor,
        );
        await timeline.append(
          ChatTimelineEntry(
            entryId: 'msg_1',
            streamContextId: 'chat:group',
            kind: ChatTimelineEntryKind.userMessage,
            timestampUtc: '2026-12-15T08:05:00.000Z',
            text: 'Look at this sk-timeline-secret',
            metadata: <String, dynamic>{
              'note': 'meta sk-timeline-secret',
              'images': <Map<String, dynamic>>[ref.toJson()],
            },
          ),
        );

        final entries = await timeline.loadRecent('chat:group');
        expect(entries.length, 1);
        final e = entries.single;
        expect(e.text, isNot(contains('sk-timeline-secret')));
        expect(e.metadata['note'], isNot(contains('sk-timeline-secret')));
        final imgs = e.metadata['images'] as List<dynamic>;
        final imgMap = imgs.single as Map<String, dynamic>;
        expect(imgMap['sha256'], sha);
        expect(imgMap['mediaId'], 'img_abcdef0123456789');
        expect(imgMap['caption'], contains('<REDACTED>'));
        expect(imgMap['caption'], isNot(contains('sk-timeline-secret')));
      },
    );

    test(
      'rejects corrupted images field in snapshot with EIO: CORRUPTED_SESSION_SNAPSHOT',
      () async {
        final store = SessionSnapshotStore(stateRootDir: tempRoot.path);
        final key = SessionKey(personaId: 'kurumi', contextId: 'chat:direct:corrupt');
        final path = await store.save(
          SessionSnapshot(
            header: _buildHeader(tempRoot, key),
            turns: const <CanonicalTurn>[CanonicalUserTurn(text: 'ok')],
            pages: const <ContextPage>[],
          ),
        );

        // Tamper turn line with invalid images type
        final lines = File(path).readAsLinesSync();
        lines[1] = jsonEncode(<String, dynamic>{
          'recordType': 'turn',
          'index': 0,
          'turnType': 'user',
          'text': 'ok',
          'images': 'not-a-list',
        });
        File(path).writeAsStringSync('${lines.join('\n')}\n');

        final loaded = await store.loadBySessionKey(key);
        expect(loaded.ok, isFalse);
        expect(loaded.error!.code, SyscallErrorCode.eio);
        expect(loaded.error!.reason, 'CORRUPTED_SESSION_SNAPSHOT');
      },
    );

    test(
      'snapshot resume does not crash after backing blob file in .agent_os/media is externally deleted',
      () async {
        final blobStore = FileMediaBlobStore(stateRootDir: tempRoot.path);
        final snapshotStore = SessionSnapshotStore(stateRootDir: tempRoot.path);
        final key = SessionKey(personaId: 'kurumi', contextId: 'chat:direct:resume');

        final payload = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6]);
        final sha = '1111111111111111111111111111111111111111111111111111111111111111';
        final ref = ImageAttachmentRef(
          mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(sha),
          sha256: sha,
          mimeType: 'image/png',
          byteLength: payload.length,
          width: 16,
          height: 16,
        );
        final putRes = await blobStore.putBlob(
          contextId: key.contextId,
          item: MediaBlobWriteItem(ref: ref, strippedBytes: payload),
        );
        expect(putRes.ok, isTrue);

        await snapshotStore.save(
          SessionSnapshot(
            header: _buildHeader(tempRoot, key),
            turns: <CanonicalTurn>[
              CanonicalUserTurn.withImages(
                text: 'Attached image',
                images: <ImageAttachmentRef>[ref],
              ),
            ],
            pages: const <ContextPage>[],
          ),
        );

        // Externally delete the backing blob file on disk
        final blobFile = File(
          blobStore.blobFilePath(
            contextId: key.contextId,
            sha256: ref.sha256,
            mimeType: ref.mimeType,
          ),
        );
        expect(blobFile.existsSync(), isTrue);
        blobFile.deleteSync();

        // Snapshot load and subsequent Segment 1 projection succeed without crashing
        final loaded = await snapshotStore.loadBySessionKey(key);
        expect(loaded.ok, isTrue);
        final turn = loaded.value!.turns.single as CanonicalUserTurn;
        expect(turn.images.single.mediaId, ref.mediaId);
        final rendered = CanonicalIrProjector.renderUserTurnContent(turn);
        expect(rendered, contains(ref.mediaId));
        expect(rendered, contains('sys_mem_pagein'));
      },
    );
  });
}
