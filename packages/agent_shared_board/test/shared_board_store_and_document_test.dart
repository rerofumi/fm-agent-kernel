import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_shared_board/agent_shared_board.dart';
import 'package:test/test.dart';

Directory _createTempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });
  return dir;
}

void main() {
  group('[D-2301] SharedBoardDocument', () {
    test('validates boardId and blocks path traversal / reserved names', () {
      expect(
        SharedBoardDocument.validateBoardId('2026-12-08_design_notes'),
        isNull,
      );
      expect(SharedBoardDocument.validateBoardId('a'), isNull);

      for (final badId in const <String>[
        '',
        '..',
        '../SOUL',
        'dir/board',
        r'dir\board',
        '_index',
        '_active',
        '-leading-dash',
      ]) {
        final err = SharedBoardDocument.validateBoardId(badId);
        expect(err, isNotNull, reason: 'Expected rejection for "$badId"');
        expect(err!.code, SyscallErrorCode.einval);
        expect(err.reason, 'INVALID_SHARED_BOARD_ID');
      }
    });

    test('round-trips JSON and summary JSON', () {
      const doc = SharedBoardDocument(
        boardId: 'notes_01',
        title: 'Architecture Notes',
        contentMarkdown: '# Title\n\nBody text',
        createdAtUtc: '2026-12-08T01:00:00.000Z',
        updatedAtUtc: '2026-12-08T02:00:00.000Z',
        lastEditedByActorType: 'bot',
        lastEditedById: 'architect',
      );

      final summary = doc.toSummaryJson();
      expect(summary['boardId'], 'notes_01');
      expect(summary['charCount'], doc.contentMarkdown.length);
      expect(summary.containsKey('contentMarkdown'), isFalse);

      final restored = SharedBoardDocument.fromJson(doc.toJson());
      expect(restored, equals(doc));
    });
  });

  group('[D-2304] SharedBoardStore', () {
    test(
      'saves, lists by updatedAtUtc desc, tracks active board, redacts secrets, and rejects traversal',
      () async {
        final homeDir = _createTempDir('fm_sb_store_');
        final store = SharedBoardStore(agentHomeDir: homeDir.path);

        // Empty state.
        expect(await store.listAll(), isEmpty);
        expect(await store.getActiveBoardId(), isNull);

        // Traversal rejection.
        final badSave = await store.save(
          const SharedBoardDocument(
            boardId: '../SOUL',
            title: 'Bad',
            createdAtUtc: '2026-12-08T01:00:00.000Z',
          ),
        );
        expect(badSave.ok, isFalse);
        expect(badSave.error!.code, SyscallErrorCode.einval);
        expect(badSave.error!.reason, 'INVALID_SHARED_BOARD_ID');

        // Save two boards (CRLF normalized to LF + secret redacted).
        final save1 = await store.save(
          const SharedBoardDocument(
            boardId: 'board_older',
            title: 'Older Board',
            contentMarkdown:
                'Line 1\r\nToken sk-1234567890abcdef1234567890abcdef',
            createdAtUtc: '2026-12-08T01:00:00.000Z',
            updatedAtUtc: '2026-12-08T01:00:00.000Z',
            lastEditedByActorType: 'human',
            lastEditedById: 'human',
          ),
        );
        expect(save1.ok, isTrue);
        expect(save1.value!.contentMarkdown, isNot(contains('\r')));
        expect(
          save1.value!.contentMarkdown,
          isNot(contains('sk-1234567890abcdef1234567890abcdef')),
        );

        final save2 = await store.save(
          const SharedBoardDocument(
            boardId: 'board_newer',
            title: 'Newer Board',
            contentMarkdown: '# Notes\n- item 1',
            createdAtUtc: '2026-12-08T01:00:00.000Z',
            updatedAtUtc: '2026-12-08T03:00:00.000Z',
            lastEditedByActorType: 'bot',
            lastEditedById: 'architect',
          ),
        );
        expect(save2.ok, isTrue);

        final all = await store.listAll();
        expect(all.map((b) => b.boardId).toList(), <String>[
          'board_newer',
          'board_older',
        ]);

        // Default active falls back to most recently updated board.
        expect(await store.getActiveBoardId(), 'board_newer');

        // Explicit activation.
        final setRes = await store.setActiveBoardId('board_older');
        expect(setRes.ok, isTrue);
        expect(await store.getActiveBoardId(), 'board_older');

        // Missing board activation returns ENOENT.
        final missingSet = await store.setActiveBoardId('missing_board');
        expect(missingSet.ok, isFalse);
        expect(missingSet.error!.code, SyscallErrorCode.enoent);

        // Deleting active board falls back to remaining board.
        final delRes = await store.delete('board_older');
        expect(delRes.ok, isTrue);
        expect(delRes.value, isTrue);
        expect(await store.getActiveBoardId(), 'board_newer');

        // Deleting last board sets active to null.
        expect((await store.delete('board_newer')).ok, isTrue);
        expect(await store.getActiveBoardId(), isNull);
      },
    );
  });

  group('[D-2304] SharedBoardCoordinator', () {
    test('supports overwrite, append, prepend, replace_text, and clear',
        () async {
      final homeDir = _createTempDir('fm_sb_coord_');
      final events = <SharedBoardEvent>[];
      final coordinator = SharedBoardCoordinator(
        agentHomeDir: homeDir.path,
        onEvent: events.add,
      );
      addTearDown(coordinator.dispose);

      final created = await coordinator.writeBoard(
        mode: 'overwrite',
        content: 'Alpha',
        actorType: 'bot',
        actorId: 'coder',
      );
      expect(created.ok, isTrue);
      expect(created.value!.created, isTrue);
      expect(created.value!.board.boardId, SharedBoardCoordinator.defaultBoardId);
      expect(created.value!.board.contentMarkdown, 'Alpha');

      final appended = await coordinator.writeBoard(
        mode: 'append',
        content: 'Beta',
      );
      expect(appended.ok, isTrue);
      expect(appended.value!.board.contentMarkdown, 'Alpha\nBeta');

      final prepended = await coordinator.writeBoard(
        mode: 'prepend',
        content: 'Zero',
      );
      expect(prepended.ok, isTrue);
      expect(prepended.value!.board.contentMarkdown, 'Zero\nAlpha\nBeta');

      final replaced = await coordinator.writeBoard(
        mode: 'replace_text',
        oldText: 'Beta',
        newText: 'Gamma',
      );
      expect(replaced.ok, isTrue);
      expect(replaced.value!.board.contentMarkdown, 'Zero\nAlpha\nGamma');

      final missingText = await coordinator.writeBoard(
        mode: 'replace_text',
        oldText: 'NO_SUCH_TEXT',
        newText: 'X',
      );
      expect(missingText.ok, isFalse);
      expect(missingText.error!.code, SyscallErrorCode.econflict);
      expect(missingText.error!.reason, 'SHARED_BOARD_TEXT_NOT_FOUND');

      final cleared = await coordinator.writeBoard(mode: 'clear');
      expect(cleared.ok, isTrue);
      expect(cleared.value!.board.contentMarkdown, isEmpty);

      expect(events.map((e) => e.kind).toList(), <SharedBoardEventKind>[
        SharedBoardEventKind.boardCreated,
        SharedBoardEventKind.boardUpdated,
        SharedBoardEventKind.boardUpdated,
        SharedBoardEventKind.boardUpdated,
        SharedBoardEventKind.boardCleared,
      ]);
    });

    test('persistence completes before onEvent notification is emitted',
        () async {
      final homeDir = _createTempDir('fm_sb_pbn_');
      String? diskContentAtNotify;
      late SharedBoardCoordinator coordinator;
      coordinator = SharedBoardCoordinator(
        agentHomeDir: homeDir.path,
        onEvent: (event) {
          final file = File(coordinator.store.boardFilePath(event.board!.boardId));
          expect(file.existsSync(), isTrue);
          diskContentAtNotify = file.readAsStringSync();
        },
      );
      addTearDown(coordinator.dispose);

      final res = await coordinator.saveBoard(
        boardId: 'sync_check',
        title: 'Sync Check',
        contentMarkdown: 'Persisted before notify',
      );
      expect(res.ok, isTrue);
      expect(diskContentAtNotify, contains('Persisted before notify'));
    });
  });
}
