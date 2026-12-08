import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

BoardCard _makeCard({
  String cardId = 'card_01',
  String title = 'Test Card',
  BoardCardState state = BoardCardState.backlog,
  bool hasConflicts = false,
  int sortOrder = 0,
  String? originChatContextId,
  String? originPersonaId,
  String? decomposedFromCardId,
  String? parentTaskId,
  String createdAtUtc = '2026-12-08T01:00:00.000Z',
}) {
  return BoardCard(
    cardId: cardId,
    title: title,
    state: state,
    hasConflicts: hasConflicts,
    parentTaskId: parentTaskId,
    targetWorkspaceDir: r'C:\repo',
    workspaceRoot: r'C:\repo\.agent_os\ws\card_01',
    sortOrder: sortOrder,
    originChatContextId: originChatContextId,
    originPersonaId: originPersonaId,
    decomposedFromCardId: decomposedFromCardId,
    createdAtUtc: createdAtUtc,
  );
}

void main() {
  group('[D-1401] BoardColumnKind & BoardCard extensions', () {
    test('resolveColumn classifies all 10 states + hasConflicts into 6 columns',
        () {
      expect(
        _makeCard(state: BoardCardState.backlog).resolveColumn(),
        BoardColumnKind.backlog,
      );
      expect(
        _makeCard(state: BoardCardState.paused).resolveColumn(),
        BoardColumnKind.backlog,
      );
      expect(
        _makeCard(state: BoardCardState.ready).resolveColumn(),
        BoardColumnKind.ready,
      );
      expect(
        _makeCard(state: BoardCardState.inProgress).resolveColumn(),
        BoardColumnKind.inProgress,
      );
      expect(
        _makeCard(state: BoardCardState.review).resolveColumn(),
        BoardColumnKind.review,
      );
      expect(
        _makeCard(state: BoardCardState.done).resolveColumn(),
        BoardColumnKind.done,
      );

      for (final blockedState in const <BoardCardState>[
        BoardCardState.needsInput,
        BoardCardState.blocked,
        BoardCardState.conflict,
        BoardCardState.failed,
      ]) {
        expect(
          _makeCard(state: blockedState).resolveColumn(),
          BoardColumnKind.blocked,
          reason: '${blockedState.wireValue} must map to blocked column',
        );
      }

      // review with unresolved conflict maps to blocked (U-03).
      expect(
        _makeCard(state: BoardCardState.review, hasConflicts: true)
            .resolveColumn(),
        BoardColumnKind.blocked,
      );
      // done stays done even if hasConflicts were ever toggled.
      expect(
        _makeCard(state: BoardCardState.done, hasConflicts: true)
            .resolveColumn(),
        BoardColumnKind.done,
      );
    });

    test('comparePriority sorts by sortOrder -> createdAtUtc -> cardId', () {
      final cards = <BoardCard>[
        _makeCard(
          cardId: 'card_b',
          sortOrder: 20,
          createdAtUtc: '2026-12-08T01:00:00.000Z',
        ),
        _makeCard(
          cardId: 'card_c',
          sortOrder: 10,
          createdAtUtc: '2026-12-08T02:00:00.000Z',
        ),
        _makeCard(
          cardId: 'card_d',
          sortOrder: 10,
          createdAtUtc: '2026-12-08T01:00:00.000Z',
        ),
        _makeCard(
          cardId: 'card_a',
          sortOrder: 10,
          createdAtUtc: '2026-12-08T01:00:00.000Z',
        ),
      ]..sort(BoardCard.comparePriority);

      expect(
        cards.map((c) => c.cardId).toList(),
        equals(<String>['card_a', 'card_d', 'card_c', 'card_b']),
      );
    });

    test('copyWith, toJson, and fromJson round-trip new fields and legacy JSON',
        () {
      final card = _makeCard(
        state: BoardCardState.ready,
        sortOrder: 30,
        originChatContextId: 'chat:direct:architect',
        originPersonaId: 'architect',
        decomposedFromCardId: 'card_parent',
        parentTaskId: 'card_parent',
      );
      final json = card.toJson();
      expect(json['column'], 'ready');
      expect(json['sortOrder'], 30);
      expect(json['originChatContextId'], 'chat:direct:architect');
      expect(json['originPersonaId'], 'architect');
      expect(json['decomposedFromCardId'], 'card_parent');

      final restored = BoardCard.fromJson(json);
      expect(restored.sortOrder, 30);
      expect(restored.originChatContextId, 'chat:direct:architect');
      expect(restored.originPersonaId, 'architect');
      expect(restored.decomposedFromCardId, 'card_parent');
      expect(restored.parentTaskId, 'card_parent');

      // Explicit null clearing via sentinel defaults.
      final cleared = restored.copyWith(
        parentTaskId: null,
        originChatContextId: null,
        originPersonaId: null,
        decomposedFromCardId: null,
        sortOrder: 5,
      );
      expect(cleared.parentTaskId, isNull);
      expect(cleared.originChatContextId, isNull);
      expect(cleared.originPersonaId, isNull);
      expect(cleared.decomposedFromCardId, isNull);
      expect(cleared.sortOrder, 5);

      // Legacy JSON without sortOrder / origin* / decomposedFromCardId.
      final legacyJson = Map<String, dynamic>.from(json)
        ..remove('sortOrder')
        ..remove('originChatContextId')
        ..remove('originPersonaId')
        ..remove('decomposedFromCardId')
        ..remove('column');
      final legacyRestored = BoardCard.fromJson(legacyJson);
      expect(legacyRestored.sortOrder, 0);
      expect(legacyRestored.originChatContextId, isNull);
      expect(legacyRestored.originPersonaId, isNull);
      expect(legacyRestored.decomposedFromCardId, isNull);
    });
  });

  group('[D-1404] SharedBoardDocument', () {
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

  group('[D-1405] PersonaManifest.icon', () {
    test('serializes and deserializes optional icon field', () {
      final manifest = PersonaManifest(
        personaId: 'architect',
        displayName: 'Architect',
        icon: 'preset:architect',
      );
      final json = manifest.toJson();
      expect(json['icon'], 'preset:architect');

      final restored = PersonaManifest.fromJson(json);
      expect(restored.icon, 'preset:architect');

      final legacy = PersonaManifest.fromJson(<String, dynamic>{
        'personaId': 'default',
      });
      expect(legacy.icon, isNull);
    });
  });

  group('[D-1406] ChatTimelineEntry', () {
    test('round-trips all entry kinds and keeps metadata immutable', () {
      for (final kind in ChatTimelineEntryKind.values) {
        final entry = ChatTimelineEntry(
          entryId: 'ent_${kind.wireValue}',
          streamContextId: 'chat:group',
          kind: kind,
          timestampUtc: '2026-12-08T03:00:00.000Z',
          personaId: 'architect',
          displayName: 'Architect',
          text: 'Hello ${kind.wireValue}',
          cwd: r'C:\repo',
          metadata: <String, dynamic>{
            'cardId': 'card_01',
            'availableActions': <String>['view_diff', 'approve_done'],
          },
        );
        final restored = ChatTimelineEntry.fromJson(entry.toJson());
        expect(restored, equals(entry));
        expect(restored.hashCode, equals(entry.hashCode));
        expect(
          () => restored.metadata['cardId'] = 'mutated',
          throwsUnsupportedError,
        );
      }
    });
  });
}
