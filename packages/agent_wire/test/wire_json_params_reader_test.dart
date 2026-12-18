import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

enum _SampleActor {
  human('human'),
  bot('bot'),
  system('system');

  const _SampleActor(this.wire);
  final String wire;
}

Matcher _throwsInvalidParams({String? messageContains, Object? data}) {
  var matcher = isA<JsonRpcException>().having(
    (e) => e.code,
    'code',
    JsonRpcErrorCodes.invalidParams,
  );
  if (messageContains != null) {
    matcher = matcher.having(
      (e) => e.message,
      'message',
      contains(messageContains),
    );
  }
  if (data != null) {
    matcher = matcher.having((e) => e.data, 'data', equals(data));
  }
  return throwsA(matcher);
}

void main() {
  group('WireJsonParamsReader presets & error factories [D-1902]', () {
    test('jsonRpc preset throws JsonRpcException(-32602) with data and formatException throws FormatException',
        () {
      const raw = <String, dynamic>{'count': 'bad'};
      final rpc = WireJsonParamsReader.jsonRpc(raw);
      final http = WireJsonParamsReader.formatException(
        raw,
        errorPrefix: 'Bad request: ',
      );

      expect(
        () => rpc.requireInt('count', data: const <String, dynamic>{'k': 1}),
        _throwsInvalidParams(
          messageContains: 'Invalid params: count must be an integer.',
          data: const <String, dynamic>{'k': 1},
        ),
      );
      expect(
        () => http.requireInt('count'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            equals('Bad request: count must be an integer.'),
          ),
        ),
      );
    });

    test('containsKey, operator[], labelOf, and fail behave consistently', () {
      final reader = WireJsonParamsReader.jsonRpc(
        const <String, dynamic>{'a': 1, 'b': null},
        fieldFormatter: (k) => 'payload.$k',
      );
      expect(reader.containsKey('a'), isTrue);
      expect(reader.containsKey('b'), isTrue);
      expect(reader.containsKey('c'), isFalse);
      expect(reader['a'], equals(1));
      expect(reader.labelOf('a'), equals('payload.a'));
      expect(
        () => reader.fail('custom failure', data: 'detail'),
        _throwsInvalidParams(
          messageContains: 'custom failure',
          data: 'detail',
        ),
      );
    });
  });

  group('WireJsonParamsReader string readers [D-1902]', () {
    test('requireString trims by default and matches AcpRpcParams default messages',
        () {
      final p = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'name': '  alice  ',
        'blank': '   ',
        'empty': '',
        'num': 42,
      });

      expect(p.requireString('name'), equals('alice'));
      expect(p.requireString('name', trim: false), equals('  alice  '));
      expect(p.requireString('empty', allowEmpty: true), equals(''));

      expect(
        () => p.requireString('missing'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: missing must be a non-empty string.',
        ),
      );
      expect(
        () => p.requireString('blank'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: blank must be a non-empty string.',
        ),
      );
      expect(
        () => p.requireString('num', allowEmpty: true),
        _throwsInvalidParams(
          messageContains: 'Invalid params: num must be a string.',
        ),
      );
    });

    test('optionalString and optionalNonEmptyString match AcpRpcParams contract',
        () {
      final p = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'present': '  val  ',
        'blank': '   ',
        'empty': '',
        'nullVal': null,
        'bad': 123,
      });

      expect(p.optionalString('missing'), isNull);
      expect(p.optionalString('nullVal'), isNull);
      expect(p.optionalString('present'), equals('  val  '));
      expect(p.optionalString('present', trim: true), equals('val'));
      expect(p.optionalNonEmptyString('present'), equals('val'));
      expect(p.optionalNonEmptyString('blank'), isNull);
      expect(p.optionalNonEmptyString('empty'), isNull);
      expect(p.optionalNonEmptyString('nullVal'), isNull);

      expect(
        () => p.optionalString('blank', trim: true, rejectEmpty: true),
        _throwsInvalidParams(
          messageContains: 'Invalid params: blank must be a non-empty string.',
        ),
      );
      expect(
        () => p.optionalString('bad', rejectEmpty: true),
        _throwsInvalidParams(
          messageContains: 'Invalid params: bad must be a non-empty string.',
        ),
      );
      expect(
        () => p.optionalNonEmptyString('bad'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: bad must be a string.',
        ),
      );
    });
  });

  group('WireJsonParamsReader numeric and boolean readers [D-1902]', () {
    test('requireInt and optionalInt enforce strict int typing and inclusive bounds',
        () {
      final p = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'neg': -1,
        'zero': 0,
        'one': 1,
        'ten': 10,
        'dbl': 1.5,
        'str': '1',
      });

      expect(p.requireInt('one', min: 1, max: 10), equals(1));
      expect(p.requireInt('ten', min: 1, max: 10), equals(10));
      expect(p.optionalInt('missing', defaultValue: 7), equals(7));
      expect(p.optionalInt('missing'), isNull);

      expect(
        () => p.requireInt('zero', min: 1),
        _throwsInvalidParams(
          messageContains: 'Invalid params: zero must be a positive integer.',
        ),
      );
      expect(
        () => p.requireInt('neg', min: 0),
        _throwsInvalidParams(
          messageContains: 'Invalid params: neg must be >= 0.',
        ),
      );
      expect(
        () => p.optionalInt('ten', max: 9),
        _throwsInvalidParams(
          messageContains: 'Invalid params: ten must be <= 9.',
        ),
      );
      for (final key in const <String>['missing', 'dbl', 'str']) {
        expect(
          () => p.requireInt(key),
          _throwsInvalidParams(
            messageContains: 'Invalid params: $key must be an integer.',
          ),
        );
      }
    });

    test('optionalDouble accepts int/double and rejects NaN, Infinity, non-num, and out-of-range',
        () {
      final p = WireJsonParamsReader.jsonRpc(<String, dynamic>{
        'intVal': 3,
        'dblVal': 2.5,
        'nan': double.nan,
        'inf': double.infinity,
        'negInf': double.negativeInfinity,
        'str': '2.5',
      });

      expect(p.optionalDouble('missing'), isNull);
      expect(p.optionalDouble('intVal'), equals(3.0));
      expect(p.optionalDouble('dblVal', min: 0.0, max: 5.0), equals(2.5));

      for (final key in const <String>['nan', 'inf', 'negInf']) {
        expect(
          () => p.optionalDouble(key),
          _throwsInvalidParams(
            messageContains: 'Invalid params: $key must be a finite number.',
          ),
        );
      }
      expect(
        () => p.optionalDouble('str'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: str must be a number.',
        ),
      );
      expect(
        () => p.optionalDouble('dblVal', min: 3.0),
        _throwsInvalidParams(
          messageContains: 'Invalid params: dblVal must be >= 3.0.',
        ),
      );
      expect(
        () => p.optionalDouble('dblVal', max: 2.0),
        _throwsInvalidParams(
          messageContains: 'Invalid params: dblVal must be <= 2.0.',
        ),
      );
    });

    test('requireBool, optionalBool (non-nullable), and optionalNullableBool enforce strict bool typing',
        () {
      final p = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'yes': true,
        'no': false,
        'nullVal': null,
        'strTrue': 'true',
      });

      expect(p.requireBool('yes'), isTrue);
      expect(p.optionalBool('missing'), isFalse);
      expect(p.optionalBool('missing', defaultValue: true), isTrue);
      expect(p.optionalBool('no', defaultValue: true), isFalse);

      expect(p.optionalNullableBool('missing'), isNull);
      expect(p.optionalNullableBool('nullVal'), isNull);
      expect(p.optionalNullableBool('yes'), isTrue);
      expect(p.optionalNullableBool('no'), isFalse);

      expect(
        () => p.requireBool('missing'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: missing must be a boolean.',
        ),
      );
      expect(
        () => p.optionalBool('strTrue'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: strTrue must be a boolean.',
        ),
      );
      expect(
        () => p.optionalNullableBool('strTrue'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: strTrue must be a boolean.',
        ),
      );
    });
  });

  group('WireJsonParamsReader list, map, cardId, and object readers [D-1902]',
      () {
    test('optionalList, requireList, optionalStringList, requireStringList validate elements',
        () {
      final p = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'tags': <Object>[' a ', 'b'],
        'empty': <Object>[],
        'badTags': <Object>['ok', 99],
        'emptyItemTags': <Object>['ok', '   '],
        'notList': 'oops',
      });

      expect(p.optionalList('missing'), isNull);
      expect(p.requireList('tags'), hasLength(2));
      final tags = p.optionalStringList('tags', trimItems: true)!;
      expect(tags, equals(const <String>['a', 'b']));
      expect(() => tags.add('c'), throwsUnsupportedError);

      expect(p.requireStringList('empty', allowEmpty: true), isEmpty);

      expect(
        () => p.requireStringList('empty'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: empty must not be empty.',
        ),
      );
      expect(
        () => p.requireStringList('missing'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: missing must be a list of strings.',
        ),
      );
      expect(
        () => p.optionalStringList('badTags'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: badTags[1] must be a string.',
        ),
      );
      expect(
        () => p.optionalStringList(
          'emptyItemTags',
          trimItems: true,
          allowEmptyItems: false,
        ),
        _throwsInvalidParams(
          messageContains: 'Invalid params: emptyItemTags[1] must not be empty.',
        ),
      );
      expect(
        () => p.requireList('notList'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: notList must be a list.',
        ),
      );
    });

    test('requirePrimaryOrFallbackString resolves primary first, falls back, and rejects missing/blank',
        () {
      final both = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'cardId': ' card-1 ',
        'taskId': 'task-1',
      });
      expect(both.requirePrimaryOrFallbackString(primaryKey: 'cardId', fallbackKey: 'taskId'), equals('card-1'));

      final fallback = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'cardId': '   ',
        'taskId': ' task-2 ',
      });
      expect(fallback.requirePrimaryOrFallbackString(primaryKey: 'cardId', fallbackKey: 'taskId'), equals('task-2'));

      final missing = WireJsonParamsReader.jsonRpc(const <String, dynamic>{});
      expect(
        () => missing.requirePrimaryOrFallbackString(primaryKey: 'cardId', fallbackKey: 'taskId'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: cardId must be a non-empty string.',
        ),
      );
    });

    test('optionalMap, requireMap, and optionalObject enforce map type and propagate factory/formatter',
        () {
      final p = WireJsonParamsReader.jsonRpc(<String, dynamic>{
        '_meta': <Object?, Object?>{
          'fm_agent_os/maxContextTokens': 0,
          1: 'normalized-key',
        },
        'badMeta': 'not-an-object',
      });

      final metaMap = p.requireMap('_meta');
      expect(metaMap['1'], equals('normalized-key'));

      expect(
        () => p.optionalMap('badMeta'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: badMeta must be an object.',
        ),
      );
      expect(p.optionalMap('badMeta', rejectNonMap: false), isNull);
      expect(p.optionalObject('badMeta', rejectNonMap: false), isNull);

      expect(
        () => p.requireMap('missing'),
        _throwsInvalidParams(
          messageContains: 'Invalid params: missing must be an object.',
        ),
      );

      final metaObj = p.optionalObject(
        '_meta',
        fieldFormatter: (k) => '_meta["$k"]',
      )!;
      expect(
        () => metaObj.optionalInt('fm_agent_os/maxContextTokens', min: 1),
        _throwsInvalidParams(
          messageContains:
              'Invalid params: _meta["fm_agent_os/maxContextTokens"] must be a positive integer.',
        ),
      );

      final httpReader = WireJsonParamsReader.formatException(
        const <String, dynamic>{
          'budget': <String, dynamic>{'maxTotalTokens': '1000'},
        },
        errorPrefix: 'HTTP 400: ',
      );
      final budgetObj = httpReader.optionalObject(
        'budget',
        fieldFormatter: (k) => 'budget.$k',
      )!;
      expect(
        () => budgetObj.optionalInt('maxTotalTokens'),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            equals('HTTP 400: budget.maxTotalTokens must be an integer.'),
          ),
        ),
      );
    });
  });

  group('WireJsonParamsReader enum readers [D-1902]', () {
    test('requireEnum and optionalEnum match wireOf tokens and format unsupported error',
        () {
      final p = WireJsonParamsReader.jsonRpc(const <String, dynamic>{
        'actor': '  BOT  ',
        'blank': '   ',
        'unknown': 'alien',
      });

      expect(
        p.requireEnum<_SampleActor>(
          'actor',
          _SampleActor.values,
          (v) => v.wire,
        ),
        equals(_SampleActor.bot),
      );
      expect(
        () => p.requireEnum<_SampleActor>(
          'actor',
          _SampleActor.values,
          (v) => v.wire,
          caseSensitive: true,
        ),
        _throwsInvalidParams(
          messageContains:
              'Invalid params: unsupported actor "BOT". Expected one of [human, bot, system].',
        ),
      );
      expect(
        p.optionalEnum<_SampleActor>(
          'missing',
          _SampleActor.values,
          (v) => v.wire,
          defaultValue: _SampleActor.human,
        ),
        equals(_SampleActor.human),
      );
      expect(
        p.optionalEnum<_SampleActor>(
          'blank',
          _SampleActor.values,
          (v) => v.wire,
          defaultValue: _SampleActor.human,
          emptyAsNull: true,
        ),
        equals(_SampleActor.human),
      );
      expect(
        () => p.optionalEnum<_SampleActor>(
          'blank',
          _SampleActor.values,
          (v) => v.wire,
        ),
        _throwsInvalidParams(
          messageContains: 'Invalid params: blank must be a non-empty string.',
        ),
      );
      expect(
        () => p.optionalEnum<_SampleActor>(
          'unknown',
          _SampleActor.values,
          (v) => v.wire,
        ),
        _throwsInvalidParams(
          messageContains:
              'Invalid params: unsupported unknown "alien". Expected one of [human, bot, system].',
        ),
      );
    });
  });
}
