import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

void main() {
  group('WireConfigOptionChoice [D-1901]', () {
    test('toJson omits description when null and includes it when set', () {
      const withoutDesc = WireConfigOptionChoice(
        value: 'high',
        name: 'High',
      );
      expect(
        withoutDesc.toJson(),
        equals(const <String, dynamic>{
          'value': 'high',
          'name': 'High',
        }),
      );

      const withDesc = WireConfigOptionChoice(
        value: 'openai/gpt-5',
        name: 'GPT-5',
        description: 'Flagship reasoning model',
      );
      expect(
        withDesc.toJson(),
        equals(const <String, dynamic>{
          'value': 'openai/gpt-5',
          'name': 'GPT-5',
          'description': 'Flagship reasoning model',
        }),
      );
    });
  });

  group('WireConfigOptionsSnapshot.parse [D-1901]', () {
    test('parses valid model and reasoning_effort entries with defensive copies',
        () {
      final rawModelOption = <String, dynamic>{
        'value': 'local-ollama/gemma4:12b',
        'name': 'Gemma 4 12B',
      };
      final rawEffortOption = <String, dynamic>{
        'value': 'medium',
        'name': 'Medium',
      };
      final raw = <dynamic>[
        <String, dynamic>{
          'id': AcpConfigOptionIds.model,
          'currentValue': 'local-ollama/gemma4:12b',
          'options': <dynamic>[rawModelOption],
        },
        <String, dynamic>{
          'id': AcpConfigOptionIds.reasoningEffort,
          'currentValue': 'medium',
          'options': <dynamic>[rawEffortOption],
        },
      ];

      final snapshot = WireConfigOptionsSnapshot.parse(raw);
      expect(snapshot.isValidList, isTrue);
      expect(snapshot.hasModelEntry, isTrue);
      expect(snapshot.modelCurrentValue, equals('local-ollama/gemma4:12b'));
      expect(snapshot.nonEmptyModelValue, equals('local-ollama/gemma4:12b'));
      expect(snapshot.modelOptionMaps, hasLength(1));
      expect(
        snapshot.modelOptionMaps.first['value'],
        equals('local-ollama/gemma4:12b'),
      );

      expect(snapshot.hasReasoningEffortEntry, isTrue);
      expect(snapshot.reasoningEffortCurrentValue, equals('medium'));
      expect(snapshot.reasoningEffortOptionMaps, hasLength(1));
      expect(
        snapshot.reasoningEffortOptionMaps.first['value'],
        equals('medium'),
      );

      // Mutating source maps does not affect parsed snapshot; option lists are unmodifiable.
      rawModelOption['value'] = 'mutated';
      expect(
        snapshot.modelOptionMaps.first['value'],
        equals('local-ollama/gemma4:12b'),
      );
      expect(
        () => snapshot.modelOptionMaps.add(<String, dynamic>{}),
        throwsUnsupportedError,
      );
      expect(
        () => snapshot.reasoningEffortOptionMaps.add(<String, dynamic>{}),
        throwsUnsupportedError,
      );
    });

    test('returns empty snapshot with isValidList=false for non-List inputs',
        () {
      for (final invalid in const <Object?>[
        null,
        'not-a-list',
        42,
        true,
        <String, dynamic>{'id': 'model'},
      ]) {
        final snapshot = WireConfigOptionsSnapshot.parse(invalid);
        expect(snapshot.isValidList, isFalse);
        expect(snapshot.hasModelEntry, isFalse);
        expect(snapshot.modelCurrentValue, isNull);
        expect(snapshot.nonEmptyModelValue, isNull);
        expect(snapshot.modelOptionMaps, isEmpty);
        expect(snapshot.hasReasoningEffortEntry, isFalse);
        expect(snapshot.reasoningEffortCurrentValue, isNull);
        expect(snapshot.reasoningEffortOptionMaps, isEmpty);
      }
    });

    test('handles empty list as valid list with no entries', () {
      final snapshot = WireConfigOptionsSnapshot.parse(const <dynamic>[]);
      expect(snapshot.isValidList, isTrue);
      expect(snapshot.hasModelEntry, isFalse);
      expect(snapshot.hasReasoningEffortEntry, isFalse);
    });

    test('is Fail-Safe against malformed elements, non-String currentValue, and non-Map options',
        () {
      final snapshot = WireConfigOptionsSnapshot.parse(<dynamic>[
        'garbage',
        123,
        null,
        <String, dynamic>{'id': 'unknown_option', 'currentValue': 'x'},
        <String, dynamic>{
          'id': 'model',
          'currentValue': 999,
          'options': <dynamic>[
            'not-a-map',
            null,
            <Object?, Object?>{1: 'numeric-key', 'value': 'm1', 'name': 'M1'},
          ],
        },
        <String, dynamic>{
          'id': 'reasoning_effort',
          'currentValue': false,
          'options': 'not-a-list',
        },
      ]);

      expect(snapshot.isValidList, isTrue);
      expect(snapshot.hasModelEntry, isTrue);
      expect(snapshot.modelCurrentValue, isNull);
      expect(snapshot.nonEmptyModelValue, isNull);
      expect(snapshot.modelOptionMaps, hasLength(1));
      expect(snapshot.modelOptionMaps.first['1'], equals('numeric-key'));
      expect(snapshot.modelOptionMaps.first['value'], equals('m1'));

      expect(snapshot.hasReasoningEffortEntry, isTrue);
      expect(snapshot.reasoningEffortCurrentValue, isNull);
      expect(snapshot.reasoningEffortOptionMaps, isEmpty);
    });

    test('handles empty string currentValue and reasoning_effort clear semantics',
        () {
      final snapshot = WireConfigOptionsSnapshot.parse(<dynamic>[
        <String, dynamic>{
          'id': 'model',
          'currentValue': '',
          'options': const <dynamic>[],
        },
        <String, dynamic>{
          'id': 'reasoning_effort',
          'currentValue': '',
          'options': const <dynamic>[],
        },
      ]);

      expect(snapshot.hasModelEntry, isTrue);
      expect(snapshot.modelCurrentValue, equals(''));
      expect(snapshot.nonEmptyModelValue, isNull);

      expect(snapshot.hasReasoningEffortEntry, isTrue);
      expect(snapshot.reasoningEffortCurrentValue, equals(''));
    });

    test('applies Last-Win semantics when duplicate ids appear', () {
      final snapshot = WireConfigOptionsSnapshot.parse(<dynamic>[
        <String, dynamic>{
          'id': 'model',
          'currentValue': 'provider/first',
          'options': <dynamic>[
            <String, dynamic>{'value': 'provider/first', 'name': 'First'},
          ],
        },
        <String, dynamic>{
          'id': 'model',
          'currentValue': 'provider/second',
          // Omit options to verify previous options list is preserved when absent.
        },
        <String, dynamic>{
          'id': 'reasoning_effort',
          'currentValue': 'low',
          'options': <dynamic>[
            <String, dynamic>{'value': 'low', 'name': 'Low'},
          ],
        },
        <String, dynamic>{
          'id': 'reasoning_effort',
          'currentValue': 'high',
          'options': <dynamic>[
            <String, dynamic>{'value': 'high', 'name': 'High'},
          ],
        },
      ]);

      expect(snapshot.modelCurrentValue, equals('provider/second'));
      expect(snapshot.modelOptionMaps, hasLength(1));
      expect(snapshot.modelOptionMaps.first['value'], equals('provider/first'));

      expect(snapshot.reasoningEffortCurrentValue, equals('high'));
      expect(snapshot.reasoningEffortOptionMaps, hasLength(1));
      expect(snapshot.reasoningEffortOptionMaps.first['value'], equals('high'));
    });
  });
}
