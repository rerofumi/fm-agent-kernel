import 'package:agent_domain/agent_domain.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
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
