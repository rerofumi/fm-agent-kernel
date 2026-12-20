import 'package:agent_domain/agent_domain.dart';
import 'package:test/test.dart';

void main() {
  // SharedBoardDocument tests moved to packages/agent_shared_board/test/ ([D-2301]).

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
