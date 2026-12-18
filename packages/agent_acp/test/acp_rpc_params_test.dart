import 'dart:async';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('AcpRpcParams boundary and type-safety tests [D-1314]', () {
    test('requireString trims by default and rejects missing, non-string, and blank',
        () {
      const p = AcpRpcParams(<String, dynamic>{
        'name': '  alice  ',
        'blank': '   ',
        'empty': '',
        'num': 42,
        'flag': true,
      });

      expect(p.requireString('name'), equals('alice'));
      expect(p.requireString('name', trim: false), equals('  alice  '));
      expect(p.requireString('empty', allowEmpty: true), equals(''));

      for (final key in const <String>['missing', 'blank', 'empty', 'num', 'flag']) {
        expect(
          () => p.requireString(key),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              JsonRpcErrorCodes.invalidParams,
            ),
          ),
          reason: 'key=$key should fail with -32602',
        );
      }
    });

    test('optionalString and optionalNonEmptyString handle null, empty, and wrong types',
        () {
      const p = AcpRpcParams(<String, dynamic>{
        'present': '  val  ',
        'blank': '   ',
        'nullVal': null,
        'bad': 123,
      });

      expect(p.optionalString('missing'), isNull);
      expect(p.optionalString('nullVal'), isNull);
      expect(p.optionalString('present'), equals('  val  '));
      expect(p.optionalString('present', trim: true), equals('val'));
      expect(p.optionalNonEmptyString('present'), equals('val'));
      expect(p.optionalNonEmptyString('blank'), isNull);
      expect(p.optionalNonEmptyString('nullVal'), isNull);

      expect(
        () => p.optionalString('blank', trim: true, rejectEmpty: true),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
      expect(
        () => p.optionalNonEmptyString('bad'),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
    });

    test('requireInt and optionalInt enforce inclusive min/max bounds and reject doubles/strings',
        () {
      const p = AcpRpcParams(<String, dynamic>{
        'zero': 0,
        'one': 1,
        'ten': 10,
        'dbl': 1.5,
        'str': '1',
      });

      expect(p.requireInt('one', min: 1, max: 10), equals(1));
      expect(p.requireInt('ten', min: 1, max: 10), equals(10));
      expect(p.optionalInt('missing', defaultValue: 7), equals(7));

      expect(
        () => p.requireInt('zero', min: 1),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
      expect(
        () => p.optionalInt('ten', max: 9),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
      for (final key in const <String>['missing', 'dbl', 'str']) {
        expect(
          () => p.requireInt(key),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              JsonRpcErrorCodes.invalidParams,
            ),
          ),
        );
      }
    });

    test('requireBool and optionalBool enforce strict boolean typing', () {
      const p = AcpRpcParams(<String, dynamic>{
        'yes': true,
        'no': false,
        'strTrue': 'true',
        'intOne': 1,
      });

      expect(p.requireBool('yes'), isTrue);
      expect(p.optionalBool('no', defaultValue: true), isFalse);
      expect(p.optionalBool('missing', defaultValue: true), isTrue);

      for (final key in const <String>['strTrue', 'intOne']) {
        expect(
          () => p.optionalBool(key),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              JsonRpcErrorCodes.invalidParams,
            ),
          ),
        );
      }
    });

    test('optionalStringList and optionalObject validate nested elements and format labels',
        () {
      const p = AcpRpcParams(<String, dynamic>{
        'tags': <Object>[' a ', 'b'],
        'badTags': <Object>['ok', 99],
        'emptyItemTags': <Object>['ok', '   '],
        '_meta': <String, dynamic>{
          'fm_agent_os/maxContextTokens': 0,
        },
        'badMeta': 'not-an-object',
      });

      expect(
        p.optionalStringList('tags', trimItems: true),
        equals(const <String>['a', 'b']),
      );
      expect(
        () => p.optionalStringList('badTags'),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
      expect(
        () => p.optionalStringList(
          'emptyItemTags',
          trimItems: true,
          allowEmptyItems: false,
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
      expect(
        () => p.optionalObject('badMeta'),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );

      final meta = p.optionalObject(
        '_meta',
        fieldFormatter: (k) => '_meta["$k"]',
      )!;
      expect(
        () => meta.optionalInt('fm_agent_os/maxContextTokens', min: 1),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => e.message,
                'message',
                contains('_meta["fm_agent_os/maxContextTokens"]'),
              ),
        ),
      );
    });

    test('requireEnum and optionalEnum match wire tokens via tryParseEnumByWire',
        () {
      const p = AcpRpcParams(<String, dynamic>{
        'actor': 'BOT',
        'blank': '   ',
        'unknown': 'alien',
      });

      expect(
        p.requireEnum<kanban.BoardActorType>(
          'actor',
          kanban.BoardActorType.values,
          (v) => v.name,
        ),
        equals(kanban.BoardActorType.bot),
      );
      expect(
        p.optionalEnum<kanban.BoardActorType>(
          'blank',
          kanban.BoardActorType.values,
          (v) => v.name,
          defaultValue: kanban.BoardActorType.human,
          emptyAsNull: true,
        ),
        equals(kanban.BoardActorType.human),
      );
      expect(
        () => p.optionalEnum<kanban.BoardActorType>(
          'unknown',
          kanban.BoardActorType.values,
          (v) => v.name,
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
    });

    test('optionalReasoningEffort, optionalModelId, and kanban optionalCardBudget validate domain fields',
        () {
      const p = AcpRpcParams(<String, dynamic>{
        'effortHigh': 'HIGH',
        'effortDefault': 'default',
        'effortBad': 'turbo',
        'effortInt': 3,
        'modelOk': 'local-ollama/gemma4:12b',
        'modelBad': 'not-a-model-id',
        'budgetOk': <String, dynamic>{
          'maxTotalTokens': 1000,
          'maxCostMicroUsd': 500,
        },
        'budgetBadField': <String, dynamic>{
          'maxTotalTokens': '1000',
        },
      });

      final high = p.optionalReasoningEffort('effortHigh')!;
      expect(high.effort, equals(ReasoningEffort.high));
      expect(high.isExplicitDefault, isFalse);

      final def = p.optionalReasoningEffort('effortDefault')!;
      expect(def.isExplicitDefault, isTrue);
      expect(def.effort, isNull);

      for (final key in const <String>['effortBad', 'effortInt']) {
        expect(
          () => p.optionalReasoningEffort(key),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              JsonRpcErrorCodes.invalidParams,
            ),
          ),
        );
      }

      final policy = ModelPolicy(
        config: ModelsConfig(
          providers: <LlmProviderId, ProviderModelsConfig>{
            LlmProviderId.localOllama: ProviderModelsConfig(
              provider: LlmProviderId.localOllama,
              enable: false,
            ),
          },
        ),
        envLoader: LlmEnvLoader(processEnvironment: const <String, String>{}),
      );
      expect(
        p.optionalModelId('modelOk'),
        equals('local-ollama/gemma4:12b'),
      );
      expect(
        () => p.optionalModelId('modelOk', policy: policy),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
      expect(
        () => p.optionalModelId('modelBad'),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );

      final budget = kanban.KanbanRpcParams(kanban.AcpRpcParams(p.raw)).optionalCardBudget('budgetOk')!;
      expect(budget.maxTotalTokens, equals(1000));
      expect(budget.maxUncachedPromptTokens, isNull);
      expect(budget.maxCostMicroUsd, equals(500));

      expect(
        () => kanban.KanbanRpcParams(kanban.AcpRpcParams(p.raw)).optionalCardBudget('budgetBadField'),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => e.message,
                'message',
                contains('budget.maxTotalTokens'),
              ),
        ),
      );
    });
  });

  group('throwSyscallRpcError mapping and SecretRedactor masking [D-1314]', () {
    test('maps EINVAL to -32602, other codes to -32000, and masks secrets', () {
      const secret = 'sk-super-secret-token-9876543210';
      final redactor = SecretRedactor()..registerSecret(secret);

      expect(
        () => throwSyscallRpcError(
          const SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_ARGS',
            message: 'Bad token $secret',
            details: <String, dynamic>{'leaked': secret},
          ),
          redactor: redactor,
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having((e) => e.message, 'message', isNot(contains(secret)))
              .having((e) => e.message, 'message', contains('<REDACTED>'))
              .having(
                (e) => (e.data as Map)['details']['leaked'],
                'redacted data',
                equals('<REDACTED>'),
              ),
        ),
      );

      expect(
        () => throwSyscallRpcError(
          const SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'IO_FAILURE',
            message: 'Disk failed with $secret',
          ),
          redactor: redactor,
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.serverError)
              .having((e) => e.message, 'message', isNot(contains(secret))),
        ),
      );

      expect(
        () => throwSyscallRpcError(
          const SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PERSONA_NOT_FOUND',
            message: 'Persona missing',
          ),
          mapEnoentToInvalidParams: true,
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );

      expect(
        () => throwSyscallRpcError(
          const SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'WORKSPACE_MISSING_ON_RESUME',
            message: 'Workspace missing',
          ),
          mapEnoentToInvalidParams: true,
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.serverError,
          ),
        ),
      );
    });

    test('AcpServer rejects invalid params with -32602 and zero side effects',
        () async {
      final c2s = StreamController<List<int>>();
      final s2c = StreamController<List<int>>();
      final serverPeer = JsonRpcPeer(input: c2s.stream, output: s2c.sink);
      final clientPeer = JsonRpcPeer(input: s2c.stream, output: c2s.sink);
      final server = AcpServer(peer: serverPeer);
      addTearDown(() async {
        await server.dispose();
        await clientPeer.close();
        await serverPeer.close();
        await c2s.close();
        await s2c.close();
      });

      await expectLater(
        clientPeer.sendRequest('initialize', <String, dynamic>{
          'protocolVersion': 'not-an-int',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );

      await expectLater(
        clientPeer.sendRequest('session/new', <String, dynamic>{
          'cwd': '',
          '_meta': <String, dynamic>{
            'fm_agent_os/maxContextTokens': 0,
          },
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.invalidParams,
          ),
        ),
      );
      expect(server.sessionIds, isEmpty);
    });
  });
}
