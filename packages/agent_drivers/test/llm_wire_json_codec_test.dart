import 'dart:convert';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('LlmWireJsonCodec ([D-1908])', () {
    test('decodeResponseJsonObjectStream decodes valid JSON objects', () async {
      final redactor = SecretRedactor();
      final decoded = await LlmWireJsonCodec.decodeResponseJsonObjectStream(
        Stream<List<int>>.fromIterable(<List<int>>[
          utf8.encode('{"id":"resp_1","ok":true}'),
        ]),
        providerLabel: 'OpenAI',
        redactor: redactor,
      );
      expect(decoded['id'], 'resp_1');
      expect(decoded['ok'], isTrue);
    });

    test('decodeResponseJsonObjectString rejects non-object JSON and redacts secrets', () {
      final redactor = SecretRedactor()..registerSecret('sk-top-secret-123');

      expect(
        () => LlmWireJsonCodec.decodeResponseJsonObjectString(
          '[1, 2, 3]',
          providerLabel: 'Gemini',
          redactor: redactor,
        ),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'INVALID_RESPONSE_FORMAT')
              .having((e) => e.error.recoverable, 'recoverable', isTrue),
        ),
      );

      try {
        LlmWireJsonCodec.decodeResponseJsonObjectString(
          '<html>sk-top-secret-123</html>',
          providerLabel: 'OpenRouter',
          redactor: redactor,
        );
        fail('Expected LlmDriverException');
      } on LlmDriverException catch (e) {
        expect(e.error.code, SyscallErrorCode.eprovider);
        expect(e.error.reason, 'INVALID_RESPONSE_FORMAT');
        expect(e.error.message, isNot(contains('sk-top-secret-123')));
      }
    });

    test('decodeToolArgumentsObject handles Map, valid JSON, empty strings, and broken JSON with redaction', () {
      final redactor = SecretRedactor()..registerSecret('tok-secret-999');

      expect(
        LlmWireJsonCodec.decodeToolArgumentsObject(
          <String, dynamic>{'path': 'a.txt'},
          toolName: 'sys_fs_read',
          redactor: redactor,
        ),
        equals(<String, dynamic>{'path': 'a.txt'}),
      );

      expect(
        LlmWireJsonCodec.decodeToolArgumentsObject(
          '   ',
          toolName: 'sys_fs_read',
          redactor: redactor,
        ),
        isEmpty,
      );

      expect(
        LlmWireJsonCodec.decodeToolArgumentsObject(
          null,
          toolName: 'sys_fs_read',
          redactor: redactor,
        ),
        isEmpty,
      );

      expect(
        () => LlmWireJsonCodec.decodeToolArgumentsObject(
          '',
          toolName: 'sys_fs_read',
          redactor: redactor,
          allowEmptyAsEmptyMap: false,
        ),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.reason, 'reason', 'INVALID_TOOL_ARGUMENTS'),
        ),
      );

      try {
        LlmWireJsonCodec.decodeToolArgumentsObject(
          '{"token": "tok-secret-999"',
          toolName: 'sys_web_fetch',
          redactor: redactor,
        );
        fail('Expected LlmDriverException');
      } on LlmDriverException catch (e) {
        expect(e.error.code, SyscallErrorCode.eprovider);
        expect(e.error.reason, 'INVALID_TOOL_ARGUMENTS');
        expect(e.error.recoverable, isTrue);
        expect(e.error.message, isNot(contains('tok-secret-999')));
      }
    });
  });
}
