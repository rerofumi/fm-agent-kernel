import 'package:agent_domain/agent_domain.dart';
import 'package:test/test.dart';

void main() {
  group('SessionKey.encodeContextDirectoryName [D-1702]', () {
    final safeSegmentPattern = RegExp(r'^[a-zA-Z0-9_-]+__[0-9a-f]{12}$');

    test('throws ArgumentError on empty or whitespace-only contextId', () {
      expect(() => SessionKey.encodeContextDirectoryName(''), throwsArgumentError);
      expect(
        () => SessionKey.encodeContextDirectoryName('   \t\n  '),
        throwsArgumentError,
      );
    });

    test('produces collision-free names for punctuation variants (chat:direct:a vs chat_direct_a)', () {
      final colon = SessionKey.encodeContextDirectoryName('chat:direct:a');
      final underscore = SessionKey.encodeContextDirectoryName('chat_direct_a');
      expect(colon, matches(safeSegmentPattern));
      expect(underscore, matches(safeSegmentPattern));
      expect(colon, isNot(equals(underscore)));

      final trimmed = SessionKey.encodeContextDirectoryName('  chat:direct:a  ');
      expect(trimmed, equals(colon));
    });

    test('neutralizes traversal, trailing dots, slashes, and NUL bytes into a single safe segment', () {
      const dangerousInputs = <String>[
        '../',
        r'..\',
        '...',
        'foo.',
        '/',
        r'\',
        '\x00',
        '../secret/../../etc/passwd',
        'a\\b\\c\\..\\d.',
      ];

      final seen = <String>{};
      for (final raw in dangerousInputs) {
        final encoded = SessionKey.encodeContextDirectoryName(raw);
        expect(encoded, matches(safeSegmentPattern), reason: 'input="$raw"');
        expect(encoded, isNot(contains('.')));
        expect(encoded, isNot(contains('/')));
        expect(encoded, isNot(contains(r'\')));
        expect(encoded, isNot(contains('\x00')));
        expect(seen.add(encoded), isTrue, reason: 'collision for input="$raw"');
      }
    });

    test('encodedContextDirectoryName shares directory across personas in chat:group and isolates 1:1 chats', () {
      final kurumiGroup = SessionKey(personaId: 'kurumi', contextId: 'chat:group');
      final chatoGroup = SessionKey(personaId: 'chato', contextId: 'chat:group');
      expect(
        kurumiGroup.encodedContextDirectoryName,
        equals(chatoGroup.encodedContextDirectoryName),
      );
      expect(
        kurumiGroup.encodedContextDirectoryName,
        equals(SessionKey.encodeContextDirectoryName('chat:group')),
      );

      final kurumiDirect = SessionKey(
        personaId: 'kurumi',
        contextId: 'chat:direct:kurumi',
      );
      final chatoDirect = SessionKey(
        personaId: 'chato',
        contextId: 'chat:direct:chato',
      );
      expect(
        kurumiDirect.encodedContextDirectoryName,
        isNot(equals(chatoDirect.encodedContextDirectoryName)),
      );
    });
  });

  group('SessionKey.isGroupChatContextId [D-2702]', () {
    test('returns true for chat:group and conference:* contexts only', () {
      expect(SessionKey.isGroupChatContextId('chat:group'), isTrue);
      expect(SessionKey.isGroupChatContextId('  chat:group  '), isTrue);
      expect(
        SessionKey.isGroupChatContextId('conference:convene:conv_1'),
        isTrue,
      );
      expect(
        SessionKey.isGroupChatContextId('  conference:room_alpha  '),
        isTrue,
      );

      expect(
        SessionKey(personaId: 'architect', contextId: 'chat:group')
            .isGroupChatContext,
        isTrue,
      );
      expect(
        SessionKey(
          personaId: 'architect',
          contextId: 'conference:convene:conv_1',
        ).isGroupChatContext,
        isTrue,
      );

      for (final nonGroup in const <String>[
        'chat:direct:architect',
        'chat:main',
        'chat:group:sub',
        'conference',
        'consult:ask_1',
        'card:01',
        'task:t1',
        'default',
      ]) {
        expect(
          SessionKey.isGroupChatContextId(nonGroup),
          isFalse,
          reason: '"$nonGroup" must not be classified as a group chat context',
        );
        expect(
          SessionKey(personaId: 'default', contextId: nonGroup)
              .isGroupChatContext,
          isFalse,
        );
      }
    });
  });
}
