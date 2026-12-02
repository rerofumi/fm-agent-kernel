import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

enum _SampleMode {
  readOnly('read_only'),
  readWrite('read_write'),
  admin('admin');

  const _SampleMode(this.wire);
  final String wire;
}

void main() {
  group('tryParseEnumByWire & parseEnumByWire ([D-1314])', () {
    test('parses wire values case-insensitively by default and respects caseSensitive', () {
      expect(
        tryParseEnumByWire(_SampleMode.values, 'READ_ONLY', (m) => m.wire),
        equals(_SampleMode.readOnly),
      );
      expect(
        tryParseEnumByWire(_SampleMode.values, '  admin  ', (m) => m.wire),
        equals(_SampleMode.admin),
      );
      expect(
        tryParseEnumByWire(
          _SampleMode.values,
          'READ_ONLY',
          (m) => m.wire,
          caseSensitive: true,
        ),
        isNull,
      );
      expect(
        tryParseEnumByWire(
          _SampleMode.values,
          'read_only',
          (m) => m.wire,
          caseSensitive: true,
        ),
        equals(_SampleMode.readOnly),
      );
      expect(
        tryParseEnumByWire(_SampleMode.values, null, (m) => m.wire),
        isNull,
      );
      expect(
        tryParseEnumByWire(_SampleMode.values, '   ', (m) => m.wire),
        isNull,
      );
    });

    test('parseEnumByWire returns fallback or throws FormatException', () {
      expect(
        parseEnumByWire(
          _SampleMode.values,
          'unknown',
          (m) => m.wire,
          fallback: _SampleMode.readOnly,
        ),
        equals(_SampleMode.readOnly),
      );
      expect(
        () => parseEnumByWire(
          _SampleMode.values,
          'unknown',
          (m) => m.wire,
          fieldName: 'mode',
        ),
        throwsA(
          isA<FormatException>().having(
            (e) => e.message,
            'message',
            contains('Unknown mode "unknown"'),
          ),
        ),
      );
    });
  });

  group('SyscallArgsReader ([D-1314])', () {
    test('reads valid typed arguments accurately', () {
      final reader = SyscallArgsReader(<String, dynamic>{
        'name': '  hello  ',
        'optStr': '  world  ',
        'count': 5,
        'optInt': 10,
        'flag': true,
        'items': <dynamic>[' a ', 'b'],
        'meta': <dynamic, dynamic>{'k': 1, 2: 'two'},
        'mode': 'read_write',
      });

      expect(reader.requireString('name'), equals('hello'));
      expect(reader.requireString('name', trim: false), equals('  hello  '));
      expect(reader.optionalString('optStr'), equals('world'));
      expect(reader.optionalString('missing'), isNull);
      expect(reader.requireInt('count', min: 1, max: 5), equals(5));
      expect(reader.optionalInt('optInt', min: 0, max: 10), equals(10));
      expect(reader.optionalInt('missingInt', defaultValue: 42), equals(42));
      expect(reader.requireBool('flag'), isTrue);
      expect(reader.optionalBool('missingBool', defaultValue: true), isTrue);
      expect(
        reader.optionalStringList('items', trimItems: true),
        equals(<String>['a', 'b']),
      );
      expect(
        reader.optionalMap('meta'),
        equals(<String, dynamic>{'k': 1, '2': 'two'}),
      );
      expect(
        reader.requireEnum('mode', _SampleMode.values, (m) => m.wire),
        equals(_SampleMode.readWrite),
      );
      expect(
        reader.optionalEnum(
          'missingMode',
          _SampleMode.values,
          (m) => m.wire,
          defaultValue: _SampleMode.admin,
        ),
        equals(_SampleMode.admin),
      );
    });

    test('returns EINVAL with INVALID_ARGS or custom reason on type/range errors', () {
      final missingStrErr = SyscallArgsReader.validate(
        const <String, dynamic>{'path': '   '},
        (r) => r.requireString('path'),
      );
      expect(missingStrErr, isNotNull);
      expect(missingStrErr!.code, equals(SyscallErrorCode.einval));
      expect(missingStrErr.reason, equals('INVALID_ARGS'));
      expect(missingStrErr.recoverable, isTrue);

      final wrongTypeStrErr = SyscallArgsReader.validate(
        const <String, dynamic>{'reason': 123},
        (r) => r.optionalString('reason'),
      );
      expect(wrongTypeStrErr?.code, equals(SyscallErrorCode.einval));

      final doubleForIntErr = SyscallArgsReader.validate(
        const <String, dynamic>{'limit': 1.5},
        (r) => r.requireInt('limit'),
      );
      expect(doubleForIntErr?.code, equals(SyscallErrorCode.einval));

      final belowMinErr = SyscallArgsReader.validate(
        const <String, dynamic>{'limit': 0},
        (r) => r.requireInt('limit', min: 1, reason: 'LIMIT_OUT_OF_RANGE'),
      );
      expect(belowMinErr?.code, equals(SyscallErrorCode.einval));
      expect(belowMinErr?.reason, equals('LIMIT_OUT_OF_RANGE'));

      final aboveMaxErr = SyscallArgsReader.validate(
        const <String, dynamic>{'limit': 101},
        (r) => r.optionalInt('limit', min: 1, max: 100),
      );
      expect(aboveMaxErr?.code, equals(SyscallErrorCode.einval));

      final badBoolErr = SyscallArgsReader.validate(
        const <String, dynamic>{'force': 'true'},
        (r) => r.optionalBool('force'),
      );
      expect(badBoolErr?.code, equals(SyscallErrorCode.einval));

      final badListItemErr = SyscallArgsReader.validate(
        const <String, dynamic>{'paths': <dynamic>['ok', 42]},
        (r) => r.optionalStringList('paths'),
      );
      expect(badListItemErr?.code, equals(SyscallErrorCode.einval));

      final emptyListItemErr = SyscallArgsReader.validate(
        const <String, dynamic>{'paths': <dynamic>['  ']},
        (r) => r.requireStringList(
          'paths',
          trimItems: true,
          allowEmptyItems: false,
        ),
      );
      expect(emptyListItemErr?.code, equals(SyscallErrorCode.einval));

      final badMapErr = SyscallArgsReader.validate(
        const <String, dynamic>{'args': <dynamic>['not-a-map']},
        (r) => r.optionalMap('args'),
      );
      expect(badMapErr?.code, equals(SyscallErrorCode.einval));

      final badEnumErr = SyscallArgsReader.validate(
        const <String, dynamic>{'mode': 'superuser'},
        (r) => r.requireEnum<_SampleMode>('mode', _SampleMode.values, (m) => m.wire),
      );
      expect(badEnumErr?.code, equals(SyscallErrorCode.einval));
      expect(badEnumErr?.message, contains('read_only'));
    });

    test('runHandler converts SyscallArgValidationException to failure result', () async {
      final failRes = await SyscallArgsReader.runHandler<Map<String, dynamic>>(
        const <String, dynamic>{'count': -1},
        (reader) async {
          final count = reader.requireInt('count', min: 0);
          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'count': count,
          });
        },
      );
      expect(failRes.isFailure, isTrue);
      expect(failRes.error!.code, equals(SyscallErrorCode.einval));
      expect(failRes.error!.reason, equals('INVALID_ARGS'));

      final okRes = await SyscallArgsReader.runHandler<Map<String, dynamic>>(
        const <String, dynamic>{'count': 3},
        (reader) async {
          final count = reader.requireInt('count', min: 0);
          return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
            'count': count,
          });
        },
      );
      expect(okRes.isSuccess, isTrue);
      expect(okRes.value!['count'], equals(3));
    });
  });

  group('JsonMapReader ([D-1314])', () {
    test('safely decodes fields with fallbacks and strict requirements', () {
      final reader = JsonMapReader(<dynamic, dynamic>{
        'str': '  abc  ',
        'numInt': 7.0,
        'wrongInt': '7',
        'flag': true,
        'wrongBool': 'yes',
        'ts': '2026-12-02T10:20:30Z',
        'badTs': 'not-a-date',
        'nested': <dynamic, dynamic>{'x': 1},
        'maps': <dynamic>[<dynamic, dynamic>{'a': 1}, 'skip', <dynamic, dynamic>{'b': 2}],
        'strs': <dynamic>['one', 2, 'three'],
        'mode': 'ADMIN',
      });

      expect(reader.requireString('str', trim: true), equals('abc'));
      expect(reader.stringOr('missing', 'def'), equals('def'));
      expect(reader.requireInt('numInt'), equals(7));
      expect(reader.optionalInt('wrongInt'), isNull);
      expect(reader.intOr('wrongInt', 99), equals(99));
      expect(reader.requireBool('flag'), isTrue);
      expect(reader.boolOr('wrongBool', false), isFalse);
      expect(
        reader.optionalUtcDateTime('ts'),
        equals(DateTime.utc(2026, 12, 2, 10, 20, 30)),
      );
      expect(reader.optionalUtcDateTime('badTs'), isNull);
      expect(reader.requireUtcDateTime('ts').isUtc, isTrue);
      expect(reader.optionalMap('nested'), equals(<String, dynamic>{'x': 1}));
      expect(reader.mapOrEmpty('missing'), isEmpty);
      expect(reader.mapList('maps'), hasLength(2));
      expect(reader.stringList('strs'), equals(<String>['one', 'three']));
      expect(
        reader.requireEnum('mode', _SampleMode.values, (m) => m.wire),
        equals(_SampleMode.admin),
      );
      expect(
        reader.enumOr(
          'missingMode',
          _SampleMode.values,
          (m) => m.wire,
          fallback: _SampleMode.readOnly,
        ),
        equals(_SampleMode.readOnly),
      );

      expect(() => reader.requireString('missing'), throwsFormatException);
      expect(() => reader.requireInt('wrongInt'), throwsFormatException);
      expect(() => reader.requireBool('wrongBool'), throwsFormatException);
    });
  });
}
