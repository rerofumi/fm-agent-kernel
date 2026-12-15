import 'dart:io';
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

MediaBlobWriteItem _makeWriteItem(
  Uint8List bytes, {
  String mimeType = 'image/png',
  int width = 10,
  int height = 10,
  String? caption,
}) {
  final digest = sha256.convert(bytes).toString();
  final ref = ImageAttachmentRef(
    mediaId: ImageAttachmentRef.deriveMediaIdFromSha256(digest),
    sha256: digest,
    mimeType: mimeType,
    byteLength: bytes.length,
    width: width,
    height: height,
    caption: caption,
  );
  return MediaBlobWriteItem(ref: ref, strippedBytes: bytes);
}

void main() {
  group('FileMediaBlobStore ([D-1702], REQ-02)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_media_blob_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'Mode C writes only under stateRootDir (agentHomeDir), never targetWorkspaceDir, and isolates 1:1 while sharing chat:group',
      () async {
        final agentHomeDir = Directory(p.join(tempRoot.path, 'bot_home'))
          ..createSync(recursive: true);
        final targetWorkspaceDir = Directory(p.join(tempRoot.path, 'target_repo'))
          ..createSync(recursive: true);

        final store = FileMediaBlobStore(stateRootDir: agentHomeDir.path);
        final payloadA = Uint8List.fromList(<int>[1, 2, 3, 4, 5, 6, 7, 8]);
        final payloadB = Uint8List.fromList(<int>[9, 8, 7, 6, 5, 4, 3, 2]);
        final itemA = _makeWriteItem(payloadA);
        final itemB = _makeWriteItem(payloadB, mimeType: 'image/jpeg');

        // 1:1 context isolation
        final putP1 = await store.putBlob(
          contextId: 'chat:direct:kurumi',
          item: itemA,
        );
        expect(putP1.ok, isTrue);

        // Mode C non-pollution of external target workspace
        expect(
          Directory(p.join(targetWorkspaceDir.path, '.agent_os')).existsSync(),
          isFalse,
        );
        // .agent_os/.gitignore created under agentHomeDir
        final gitignore = File(p.join(agentHomeDir.path, '.agent_os', '.gitignore'));
        expect(gitignore.existsSync(), isTrue);
        expect(gitignore.readAsStringSync(), '*\n');

        // Another 1:1 persona cannot read kurumi's blob
        final existsInP2 = await store.existsBlob(
          contextId: 'chat:direct:chato',
          sha256: itemA.ref.sha256,
          mimeType: itemA.ref.mimeType,
        );
        expect(existsInP2.ok, isTrue);
        expect(existsInP2.value, isFalse);

        final readInP2 = await store.readBlob(
          contextId: 'chat:direct:chato',
          sha256: itemA.ref.sha256,
          mimeType: itemA.ref.mimeType,
        );
        expect(readInP2.ok, isFalse);
        expect(readInP2.error!.code, SyscallErrorCode.enoent);
        expect(readInP2.error!.reason, 'MEDIA_BLOB_NOT_FOUND');

        // Group chat zero-copy sharing across personas (same contextId: chat:group)
        final putGroup = await store.putBlob(
          contextId: 'chat:group',
          item: itemB,
        );
        expect(putGroup.ok, isTrue);

        final keyKurumiGroup = SessionKey(
          personaId: 'kurumi',
          contextId: 'chat:group',
        );
        final keyChatoGroup = SessionKey(
          personaId: 'chato',
          contextId: 'chat:group',
        );
        expect(
          store.contextDirPath(keyKurumiGroup.contextId),
          store.contextDirPath(keyChatoGroup.contextId),
        );

        final readGroup = await store.readBlob(
          contextId: keyChatoGroup.contextId,
          sha256: itemB.ref.sha256,
          mimeType: itemB.ref.mimeType,
        );
        expect(readGroup.ok, isTrue);
        expect(readGroup.value, equals(payloadB));
      },
    );

    test(
      'encodedContextId avoids collisions (chat:direct:a vs chat_direct_a) and neutralizes traversal inputs',
      () async {
        final store = FileMediaBlobStore(stateRootDir: tempRoot.path);
        final dirA = store.contextDirPath('chat:direct:a');
        final dirB = store.contextDirPath('chat_direct_a');
        expect(dirA, isNot(equals(dirB)));

        for (final tricky in <String>[
          '../escape',
          r'..\escape',
          '...',
          'foo.',
          'a/b/c',
          'ctx\x00null',
        ]) {
          final dir = store.contextDirPath(tricky);
          expect(p.isWithin(store.mediaRootDir, dir), isTrue);
          final seg = p.basename(dir);
          expect(RegExp(r'^[a-zA-Z0-9_-]+$').hasMatch(seg), isTrue);
        }
      },
    );

    test(
      'idempotent duplicate SHA-256 skip, zero leftover .tmp files, and invalid ref rejection',
      () async {
        final store = FileMediaBlobStore(stateRootDir: tempRoot.path);
        final bytes = Uint8List.fromList(<int>[10, 20, 30, 40]);
        final item = _makeWriteItem(bytes);

        final first = await store.putBlob(contextId: 'session:s1', item: item);
        expect(first.ok, isTrue);

        final second = await store.putBlob(contextId: 'session:s1', item: item);
        expect(second.ok, isTrue);

        final ctxDir = Directory(store.contextDirPath('session:s1'));
        final entries = ctxDir.listSync(followLinks: false);
        expect(entries.length, 1);
        expect(entries.any((e) => e.path.contains('.tmp.')), isFalse);

        // Invalid sha256 or unsupported mimeType rejected with EINVAL: INVALID_MEDIA_REF
        final badSha = await store.readBlob(
          contextId: 'session:s1',
          sha256: 'not-a-sha256',
          mimeType: 'image/png',
        );
        expect(badSha.ok, isFalse);
        expect(badSha.error!.code, SyscallErrorCode.einval);
        expect(badSha.error!.reason, 'INVALID_MEDIA_REF');

        final badMime = await store.existsBlob(
          contextId: 'session:s1',
          sha256: item.ref.sha256,
          mimeType: 'image/gif',
        );
        expect(badMime.ok, isFalse);
        expect(badMime.error!.code, SyscallErrorCode.einval);
        expect(badMime.error!.reason, 'INVALID_MEDIA_REF');
      },
    );

    test(
      'ledgerless 50-blob quota: 50th succeeds, 51st and 49+2 batch fail atomically with EDQUOT, duplicate SHA-256 still succeeds at 50',
      () async {
        final store = FileMediaBlobStore(stateRootDir: tempRoot.path);
        final items = List<MediaBlobWriteItem>.generate(
          51,
          (i) => _makeWriteItem(Uint8List.fromList(<int>[0xAA, i, i ^ 0x55])),
        );

        // Fill 49 blobs
        final batch49 = await store.putBlobsBatch(
          contextId: 'ctx:quota_count',
          items: items.sublist(0, 49),
        );
        expect(batch49.ok, isTrue);

        // 49 + 2 net-new batch must fail with 0 net-new files written
        final overflowBatch = await store.putBlobsBatch(
          contextId: 'ctx:quota_count',
          items: <MediaBlobWriteItem>[items[49], items[50]],
        );
        expect(overflowBatch.ok, isFalse);
        expect(overflowBatch.error!.code, SyscallErrorCode.edquot);
        expect(overflowBatch.error!.reason, 'MEDIA_QUOTA_EXCEEDED');

        final ctxDir = Directory(store.contextDirPath('ctx:quota_count'));
        expect(ctxDir.listSync(followLinks: false).length, 49);

        // 50th blob succeeds
        final put50 = await store.putBlob(
          contextId: 'ctx:quota_count',
          item: items[49],
        );
        expect(put50.ok, isTrue);
        expect(ctxDir.listSync(followLinks: false).length, 50);

        // Re-sending existing SHA-256 at 50-blob limit succeeds (0 net-new)
        final dupAt50 = await store.putBlob(
          contextId: 'ctx:quota_count',
          item: items[0],
        );
        expect(dupAt50.ok, isTrue);

        // 51st net-new fails with EDQUOT
        final put51 = await store.putBlob(
          contextId: 'ctx:quota_count',
          item: items[50],
        );
        expect(put51.ok, isFalse);
        expect(put51.error!.code, SyscallErrorCode.edquot);
        expect(put51.error!.reason, 'MEDIA_QUOTA_EXCEEDED');
        expect(ctxDir.listSync(followLinks: false).length, 50);
      },
    );

    test(
      'ledgerless 100 MiB byte quota: exact limit succeeds and limit + 1 B fails atomically with EDQUOT',
      () async {
        // Verify default constant is exactly 100 MiB.
        expect(FileMediaBlobStore.defaultMaxBytesPerContext, 104857600);

        // Test exact boundary with custom 1024-byte cap as well as exact 100 MiB math.
        final store = FileMediaBlobStore(
          stateRootDir: tempRoot.path,
          maxBytesPerContext: 1024,
        );
        final chunk512A = Uint8List(512)..fillRange(0, 512, 1);
        final chunk512B = Uint8List(512)..fillRange(0, 512, 2);
        final chunk1B = Uint8List.fromList(<int>[99]);

        final exact = await store.putBlobsBatch(
          contextId: 'ctx:quota_bytes',
          items: <MediaBlobWriteItem>[
            _makeWriteItem(chunk512A),
            _makeWriteItem(chunk512B),
          ],
        );
        expect(exact.ok, isTrue);

        // +1 byte exceeds limit -> EDQUOT, 0 new files written
        final over1 = await store.putBlob(
          contextId: 'ctx:quota_bytes',
          item: _makeWriteItem(chunk1B),
        );
        expect(over1.ok, isFalse);
        expect(over1.error!.code, SyscallErrorCode.edquot);
        expect(over1.error!.reason, 'MEDIA_QUOTA_EXCEEDED');

        final ctxDir = Directory(store.contextDirPath('ctx:quota_bytes'));
        expect(ctxDir.listSync(followLinks: false).length, 2);
      },
    );

    test(
      'Fail-Closed symlink/junction rejection on context directory',
      () async {
        final store = FileMediaBlobStore(stateRootDir: tempRoot.path);
        final outsideDir = Directory(p.join(tempRoot.path, 'outside_target'))
          ..createSync(recursive: true);

        Directory(store.mediaRootDir).createSync(recursive: true);
        final ctxPath = store.contextDirPath('ctx:linked');

        var linkCreated = false;
        try {
          if (Platform.isWindows) {
            final res = Process.runSync(
              'cmd',
              <String>['/c', 'mklink', '/J', ctxPath, outsideDir.path],
            );
            linkCreated = res.exitCode == 0;
          } else {
            Link(ctxPath).createSync(outsideDir.path);
            linkCreated = true;
          }
        } catch (_) {
          linkCreated = false;
        }
        expect(linkCreated, isTrue, reason: 'Directory link/junction must be creatable for symlink test.');

        final item = _makeWriteItem(Uint8List.fromList(<int>[1, 2, 3]));
        final putRes = await store.putBlob(contextId: 'ctx:linked', item: item);
        expect(putRes.ok, isFalse);
        expect(putRes.error!.code, SyscallErrorCode.eperm);
        expect(putRes.error!.reason, 'MEDIA_SYMLINK_DENIED');

        final readRes = await store.readBlob(
          contextId: 'ctx:linked',
          sha256: item.ref.sha256,
          mimeType: item.ref.mimeType,
        );
        expect(readRes.ok, isFalse);
        expect(readRes.error!.code, SyscallErrorCode.eperm);
        expect(readRes.error!.reason, 'MEDIA_SYMLINK_DENIED');

        final existsRes = await store.existsBlob(
          contextId: 'ctx:linked',
          sha256: item.ref.sha256,
          mimeType: item.ref.mimeType,
        );
        expect(existsRes.ok, isFalse);
        expect(existsRes.error!.code, SyscallErrorCode.eperm);
        expect(existsRes.error!.reason, 'MEDIA_SYMLINK_DENIED');
      },
    );

    test(
      'VFS HostFsDriver blocks agent read/write/glob/grep access to /workspace/.agent_os/media',
      () async {
        final store = FileMediaBlobStore(stateRootDir: tempRoot.path);
        final item = _makeWriteItem(Uint8List.fromList(<int>[1, 2, 3, 4]));
        final putRes = await store.putBlob(contextId: 'session:s1', item: item);
        expect(putRes.ok, isTrue);

        final encodedCtx = SessionKey.encodeContextDirectoryName('session:s1');
        final vPath = '/workspace/.agent_os/media/$encodedCtx/${item.ref.blobFileName}';

        final ns = VfsNamespace(workspaceHostRoot: tempRoot.path);
        final fs = HostFsDriver(namespace: ns);

        final readRes = await fs.readLines(path: vPath);
        expect(readRes.ok, isFalse);
        expect(
          readRes.error!.code,
          anyOf(SyscallErrorCode.eacces, SyscallErrorCode.eperm),
        );

        final writeRes = await fs.writeFile(path: vPath, content: 'overwrite');
        expect(writeRes.ok, isFalse);
        expect(
          writeRes.error!.code,
          anyOf(SyscallErrorCode.eacces, SyscallErrorCode.eperm),
        );

        final globRes = await fs.glob(
          pattern: '*',
          subpath: '/workspace/.agent_os/media',
        );
        expect(globRes.ok, isFalse);
        expect(
          globRes.error!.code,
          anyOf(SyscallErrorCode.eacces, SyscallErrorCode.eperm),
        );

        final grepRes = await fs.grep(
          pattern: 'a',
          subpath: '/workspace/.agent_os/media',
        );
        expect(grepRes.ok, isFalse);
        expect(
          grepRes.error!.code,
          anyOf(SyscallErrorCode.eacces, SyscallErrorCode.eperm),
        );
      },
    );
  });
}
