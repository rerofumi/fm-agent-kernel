import 'dart:convert';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

LlmChatRequest _buildRequest(
  String canonicalModel, {
  ReasoningEffort? reasoningEffort,
  double? temperature,
  int? maxTokens,
}) {
  return LlmChatRequest(
    sessionId: 'sess_1',
    sessionUuid: 'uuid-1234',
    model: ModelIdentifier.parse(canonicalModel).value!,
    prompt: ProjectedPrompt(
      messages: <ProjectedMessage>[
        ProjectedMessage(role: ProjectedRole.system, content: 'System prompt'),
        ProjectedMessage(role: ProjectedRole.user, content: 'Hello'),
      ],
      tools: const <SyscallToolSchema>[],
    ),
    temperature: temperature,
    maxTokens: maxTokens,
    reasoningEffort: reasoningEffort,
  );
}

void main() {
  group('B-01 Unspecified invariance across all 7 providers [D-1005]', () {
    test('emits zero reasoning/thinking keys when request.reasoningEffort == null', () {
      final openAiBody = OpenAiDriver(apiKey: 'k').buildRequestBody(
        _buildRequest('openai/gpt-5.4'),
      );
      expect(openAiBody.containsKey('reasoning'), isFalse);
      expect(openAiBody.containsKey('reasoning_effort'), isFalse);

      final openRouterBody = OpenRouterDriver(apiKey: 'k').buildRequestBody(
        _buildRequest('openrouter/anthropic/claude-sonnet-4'),
      );
      expect(openRouterBody.containsKey('reasoning'), isFalse);
      expect(openRouterBody.containsKey('reasoning_effort'), isFalse);

      final geminiBody = GeminiDriver(apiKey: 'k').buildRequestBody(
        _buildRequest('gemini/gemini-3-pro-preview'),
      );
      expect(geminiBody.containsKey('generationConfig'), isFalse);

      final ollamaLocalBody = OllamaDriver.local().buildRequestBody(
        _buildRequest('local-ollama/gpt-oss:20b'),
      );
      expect(ollamaLocalBody.containsKey('think'), isFalse);

      final ollamaCloudBody = OllamaDriver.cloud(apiKey: 'k').buildRequestBody(
        _buildRequest('ollama-cloud/qwen3.8:32b'),
      );
      expect(ollamaCloudBody.containsKey('think'), isFalse);

      final nousBody = NousPortalDriver(apiKey: 'k').buildRequestBody(
        _buildRequest('nous-portal/Hermes-4-70B'),
      );
      expect(nousBody.containsKey('reasoning'), isFalse);
      expect(nousBody.containsKey('reasoning_effort'), isFalse);

      final compatBody = LocalOpenAiCompatDriver(
        baseUrl: 'http://127.0.0.1:8080',
      ).buildRequestBody(
        _buildRequest('openai-compat/local-model'),
      );
      expect(compatBody.containsKey('reasoning'), isFalse);
      expect(compatBody.containsKey('reasoning_effort'), isFalse);
    });
  });

  group('OpenAiDriver reasoning.effort & 9-family nearest-shift [D-1005 §5.1]', () {
    final driver = OpenAiDriver(apiKey: 'k');

    test('omits reasoning key for non-reasoning models (gpt-4o, gpt-4.1) and preserves temperature', () {
      for (final model in const <String>['openai/gpt-4o', 'openai/gpt-4.1-mini']) {
        final body = driver.buildRequestBody(
          _buildRequest(
            model,
            reasoningEffort: ReasoningEffort.high,
            temperature: 0.4,
          ),
        );
        expect(body.containsKey('reasoning'), isFalse);
        expect(body['temperature'], equals(0.4));
      }
    });

    test('maps all 9 reasoning model families with nearest-shift & lower-side tie-break', () {
      final cases = <(String, ReasoningEffort, String)>[
        // 1. o1 / o3 / o4 -> [low, medium, high]
        ('openai/o1', ReasoningEffort.off, 'low'),
        ('openai/o3-mini', ReasoningEffort.minimal, 'low'),
        ('openai/o4-mini', ReasoningEffort.max, 'high'),
        // 2. gpt-5.4-pro -> [medium, high, xhigh] (must precede gpt-5.4)
        ('openai/gpt-5.4-pro', ReasoningEffort.off, 'medium'),
        ('openai/gpt-5.4-pro', ReasoningEffort.max, 'xhigh'),
        // 3. gpt-5.2 / gpt-5.3 / gpt-5.4 -> [off, low, medium, high, xhigh]
        ('openai/gpt-5.2', ReasoningEffort.minimal, 'none'), // tie: off(0) vs low(2) -> off -> "none"
        ('openai/gpt-5.3', ReasoningEffort.off, 'none'),
        ('openai/gpt-5.4', ReasoningEffort.max, 'xhigh'),
        // 4. gpt-5.1 -> [off, low, medium, high]
        ('openai/gpt-5.1', ReasoningEffort.minimal, 'none'), // tie -> low side off
        ('openai/gpt-5.1', ReasoningEffort.xhigh, 'high'),
        // 5. gpt-5.5..5.9 -> all 7 levels
        ('openai/gpt-5.5', ReasoningEffort.off, 'none'),
        ('openai/gpt-5.5', ReasoningEffort.max, 'max'),
        // 6. other gpt-5* -> [minimal, low, medium, high]
        ('openai/gpt-5', ReasoningEffort.off, 'minimal'),
        ('openai/gpt-5-mini', ReasoningEffort.xhigh, 'high'),
        // 7. gpt-6.1-sol -> [low, medium, high, xhigh, max]
        ('openai/gpt-6.1-sol', ReasoningEffort.off, 'low'),
        ('openai/gpt-6.1-sol', ReasoningEffort.minimal, 'low'),
        ('openai/gpt-6.1-sol', ReasoningEffort.max, 'max'),
        // 8. gpt-6-astra / gpt-6.2-astra / gpt-6.2-sol -> [minimal..max]
        ('openai/gpt-6-astra', ReasoningEffort.off, 'minimal'),
        ('openai/gpt-6.2-astra', ReasoningEffort.off, 'minimal'),
        ('openai/gpt-6.2-sol', ReasoningEffort.max, 'max'),
        // 9. other gpt-6* / gpt-7+ -> all 7 levels
        ('openai/gpt-6', ReasoningEffort.off, 'none'),
        ('openai/gpt-7-preview', ReasoningEffort.max, 'max'),
      ];

      for (final (model, effort, expectedWire) in cases) {
        final body = driver.buildRequestBody(
          _buildRequest(model, reasoningEffort: effort),
        );
        expect(
          body['reasoning'],
          equals(<String, dynamic>{'effort': expectedWire}),
          reason: '$model + ${effort.wireValue} -> $expectedWire',
        );
        if (expectedWire == 'none') {
          expect(
            body.containsKey('include'),
            isFalse,
            reason: '$model + ${effort.wireValue} -> none omits include',
          );
        } else {
          expect(
            body['include'],
            equals(const <String>['reasoning.encrypted_content']),
          );
        }
        expect(body.containsKey('temperature'), isFalse);
      }
    });

    test('omits include when ReasoningEffort.off resolves to none and keeps include when unspecified or active', () {
      final offBody = driver.buildRequestBody(
        _buildRequest('openai/gpt-5.4', reasoningEffort: ReasoningEffort.off),
      );
      expect(offBody['reasoning'], equals(<String, dynamic>{'effort': 'none'}));
      expect(offBody.containsKey('include'), isFalse);

      final defaultBody = driver.buildRequestBody(
        _buildRequest('openai/gpt-5.4'),
      );
      expect(defaultBody.containsKey('reasoning'), isFalse);
      expect(
        defaultBody['include'],
        equals(const <String>['reasoning.encrypted_content']),
      );

      final lowBody = driver.buildRequestBody(
        _buildRequest('openai/gpt-5.4', reasoningEffort: ReasoningEffort.low),
      );
      expect(lowBody['reasoning'], equals(<String, dynamic>{'effort': 'low'}));
      expect(
        lowBody['include'],
        equals(const <String>['reasoning.encrypted_content']),
      );
    });

    test('skips corrupted reasoning items containing <REDACTED> in encrypted_content', () {
      final req = LlmChatRequest(
        sessionId: 'sess_corrupt',
        sessionUuid: 'uuid-corrupt',
        model: ModelIdentifier.parse('openai/gpt-5.4').value!,
        prompt: ProjectedPrompt(
          messages: <ProjectedMessage>[
            ProjectedMessage(role: ProjectedRole.user, content: 'Hi'),
            ProjectedMessage(
              role: ProjectedRole.assistant,
              content: 'Checking tool',
              toolCalls: <ProjectedToolCall>[
                ProjectedToolCall(
                  id: 'call_norm_1',
                  name: 'sys_list_dir',
                  arguments: const <String, dynamic>{'path': '/workspace'},
                ),
              ],
              rawReasoningDetails: <String, dynamic>{
                'format': OpenAiDriver.reasoningDetailsFormat,
                'output': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'reasoning',
                    'id': 'rs_corrupt',
                    'encrypted_content': 'abc_<REDACTED>_def',
                  },
                  <String, dynamic>{
                    'type': 'function_call',
                    'call_id': 'call_orig_1',
                    'name': 'sys_list_dir',
                    'arguments': '{"path":"/workspace"}',
                  },
                ],
              },
            ),
            ProjectedMessage(
              role: ProjectedRole.tool,
              toolCallId: 'call_norm_1',
              content: '[]',
            ),
          ],
          tools: const <SyscallToolSchema>[],
        ),
      );

      final body = driver.buildRequestBody(req);
      final input = (body['input'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(input.any((item) => item['type'] == 'reasoning'), isFalse);
      expect(
        input.any(
          (item) =>
              item['type'] == 'function_call' &&
              item['call_id'] == 'call_orig_1',
        ),
        isTrue,
      );
    });

    test('retries once with stripReasoningReplay=true on HTTP 400 invalid_encrypted_content and succeeds', () async {
      final sentBodies = <Map<String, dynamic>>[];
      var callCount = 0;

      final mockClient = MockClient.streaming((request, bodyStream) async {
        callCount++;
        final body = jsonDecode(
          utf8.decode(await bodyStream.toBytes()),
        ) as Map<String, dynamic>;
        sentBodies.add(body);

        if (callCount == 1) {
          return http.StreamedResponse(
            Stream<List<int>>.value(
              utf8.encode(
                jsonEncode(<String, dynamic>{
                  'error': <String, dynamic>{
                    'code': 'invalid_encrypted_content',
                    'message': 'The encrypted content could not be verified.',
                  },
                }),
              ),
            ),
            400,
          );
        }

        final sse = 'data: ${jsonEncode(<String, dynamic>{
          'type': 'response.output_text.delta',
          'delta': 'Recovered!',
        })}\n\n'
            'data: ${jsonEncode(<String, dynamic>{
          'type': 'response.completed',
          'response': <String, dynamic>{
            'output': <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'message',
                'role': 'assistant',
                'content': <Map<String, dynamic>>[
                  <String, dynamic>{'type': 'output_text', 'text': 'Recovered!'},
                ],
              },
            ],
            'usage': <String, dynamic>{
              'input_tokens': 10,
              'output_tokens': 2,
              'total_tokens': 12,
            },
          },
        })}\n\n';
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(sse)),
          200,
        );
      });

      final retryDriver = OpenAiDriver(apiKey: 'k', httpClient: mockClient);
      final req = LlmChatRequest(
        sessionId: 'sess_retry',
        sessionUuid: 'uuid-retry',
        model: ModelIdentifier.parse('openai/gpt-5.4').value!,
        prompt: ProjectedPrompt(
          messages: <ProjectedMessage>[
            ProjectedMessage(role: ProjectedRole.user, content: 'Run'),
            ProjectedMessage(
              role: ProjectedRole.assistant,
              content: 'Calling tool',
              toolCalls: <ProjectedToolCall>[
                ProjectedToolCall(
                  id: 'call_norm_1',
                  name: 'sys_list_dir',
                  arguments: const <String, dynamic>{'path': '/workspace'},
                ),
              ],
              rawReasoningDetails: <String, dynamic>{
                'format': OpenAiDriver.reasoningDetailsFormat,
                'output': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'reasoning',
                    'id': 'rs_bad_server',
                    'encrypted_content': 'opaque_but_rejected_by_server',
                  },
                  <String, dynamic>{
                    'type': 'function_call',
                    'call_id': 'call_orig_1',
                    'name': 'sys_list_dir',
                    'arguments': '{"path":"/workspace"}',
                  },
                ],
              },
            ),
            ProjectedMessage(
              role: ProjectedRole.tool,
              toolCallId: 'call_norm_1',
              content: '[]',
            ),
          ],
          tools: const <SyscallToolSchema>[],
        ),
      );

      final events = await retryDriver.chatStream(req).toList();
      expect(callCount, equals(2));
      final firstInput =
          (sentBodies[0]['input'] as List<dynamic>).cast<Map<String, dynamic>>();
      final secondInput =
          (sentBodies[1]['input'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(firstInput.any((i) => i['type'] == 'reasoning'), isTrue);
      expect(secondInput.any((i) => i['type'] == 'reasoning'), isFalse);
      expect(
        secondInput.any(
          (i) => i['type'] == 'message' && i['role'] == 'assistant',
        ),
        isTrue,
      );
      expect(
        secondInput.any(
          (i) =>
              i['type'] == 'function_call' && i['call_id'] == 'call_norm_1',
        ),
        isTrue,
      );
      final done = events.whereType<LlmDoneEvent>().single;
      expect(done.response.content, equals('Recovered!'));
    });

    test('throws PROVIDER_BAD_REQUEST after 1 retry if retry also returns HTTP 400', () async {
      var callCount = 0;
      final mockClient = MockClient.streaming((request, bodyStream) async {
        callCount++;
        await bodyStream.drain<void>();
        return http.StreamedResponse(
          Stream<List<int>>.value(
            utf8.encode(
              '{"error":{"code":"invalid_encrypted_content","message":"still bad"}}',
            ),
          ),
          400,
        );
      });

      final retryDriver = OpenAiDriver(apiKey: 'k', httpClient: mockClient);
      final req = LlmChatRequest(
        sessionId: 'sess_retry_fail',
        sessionUuid: 'uuid-retry-fail',
        model: ModelIdentifier.parse('openai/gpt-5.4').value!,
        prompt: ProjectedPrompt(
          messages: <ProjectedMessage>[
            ProjectedMessage(role: ProjectedRole.user, content: 'Run'),
            ProjectedMessage(
              role: ProjectedRole.assistant,
              content: 'Thinking',
              rawReasoningDetails: <String, dynamic>{
                'format': OpenAiDriver.reasoningDetailsFormat,
                'output': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'reasoning',
                    'id': 'rs_1',
                    'encrypted_content': 'opaque_payload',
                  },
                ],
              },
            ),
          ],
          tools: const <SyscallToolSchema>[],
        ),
      );

      await expectLater(
        retryDriver.chatStream(req).drain<void>(),
        throwsA(
          isA<LlmDriverException>().having(
            (e) => e.error.reason,
            'reason',
            'PROVIDER_BAD_REQUEST',
          ),
        ),
      );
      expect(callCount, equals(2));
    });

    test('does not retry HTTP 400 invalid_encrypted_content when request has no replayed reasoning item', () async {
      var callCount = 0;
      final mockClient = MockClient.streaming((request, bodyStream) async {
        callCount++;
        await bodyStream.drain<void>();
        return http.StreamedResponse(
          Stream<List<int>>.value(
            utf8.encode(
              '{"error":{"code":"invalid_encrypted_content","message":"bad"}}',
            ),
          ),
          400,
        );
      });

      final noRetryDriver = OpenAiDriver(apiKey: 'k', httpClient: mockClient);
      await expectLater(
        noRetryDriver
            .chatStream(_buildRequest('openai/gpt-5.4'))
            .drain<void>(),
        throwsA(
          isA<LlmDriverException>().having(
            (e) => e.error.reason,
            'reason',
            'PROVIDER_BAD_REQUEST',
          ),
        ),
      );
      expect(callCount, equals(1));
    });
  });

  group('OpenRouterDriver reasoning.effort & subfamily nearest-shift [D-1005 §5.2]', () {
    final driver = OpenRouterDriver(apiKey: 'k');

    test('emits reasoning.effort for generic models across all 7 levels and never emits reasoning_effort', () {
      for (final effort in ReasoningEffort.values) {
        final body = driver.buildRequestBody(
          _buildRequest(
            'openrouter/anthropic/claude-sonnet-4',
            reasoningEffort: effort,
          ),
        );
        expect(body.containsKey('reasoning_effort'), isFalse);
        expect(
          body['reasoning'],
          equals(<String, dynamic>{'effort': effort.openAiWireValue}),
        );
      }
    });

    test('applies zero-HTTP subfamily shifts for openai/* and google/gemini-3+* without thinkingBudget', () {
      // openai/o3 + off -> low
      final o3Body = driver.buildRequestBody(
        _buildRequest('openrouter/openai/o3', reasoningEffort: ReasoningEffort.off),
      );
      expect(o3Body['reasoning'], equals(<String, dynamic>{'effort': 'low'}));

      // openai/gpt-5.4-pro + off -> medium
      final proBody = driver.buildRequestBody(
        _buildRequest(
          'openrouter/openai/gpt-5.4-pro',
          reasoningEffort: ReasoningEffort.off,
        ),
      );
      expect(proBody['reasoning'], equals(<String, dynamic>{'effort': 'medium'}));

      // openai/gpt-4o -> reasoning omitted
      final gpt4oBody = driver.buildRequestBody(
        _buildRequest(
          'openrouter/openai/gpt-4o',
          reasoningEffort: ReasoningEffort.high,
        ),
      );
      expect(gpt4oBody.containsKey('reasoning'), isFalse);
      expect(gpt4oBody.containsKey('reasoning_effort'), isFalse);

      // google/gemini-3-pro-preview + off -> low, medium -> low (lower-side tie-break)
      final gem3Off = driver.buildRequestBody(
        _buildRequest(
          'openrouter/google/gemini-3-pro-preview',
          reasoningEffort: ReasoningEffort.off,
        ),
      );
      expect(gem3Off['reasoning'], equals(<String, dynamic>{'effort': 'low'}));
      expect(gem3Off.containsKey('thinkingBudget'), isFalse);

      final gem3Med = driver.buildRequestBody(
        _buildRequest(
          'openrouter/google/gemini-3-pro-preview',
          reasoningEffort: ReasoningEffort.medium,
        ),
      );
      expect(gem3Med['reasoning'], equals(<String, dynamic>{'effort': 'low'}));

      // google/gemini-2.5-pro -> generic 7-level OpenRouter reasoning.effort, no thinkingBudget (B-03)
      final gem25Body = driver.buildRequestBody(
        _buildRequest(
          'openrouter/google/gemini-2.5-pro',
          reasoningEffort: ReasoningEffort.off,
        ),
      );
      expect(gem25Body['reasoning'], equals(<String, dynamic>{'effort': 'none'}));
      expect(gem25Body.toString(), isNot(contains('thinkingBudget')));
    });
  });

  group('GeminiDriver Gemini 3+ thinkingLevel & B-03 2.5 exclusion [D-1005 §5.3]', () {
    final driver = GeminiDriver(apiKey: 'k');

    test('never generates thinkingConfig or thinkingBudget for Gemini 2.5 / 2.0 / 1.5 (B-03)', () {
      for (final model in const <String>[
        'gemini/gemini-2.5-pro',
        'gemini/gemini-2.5-flash',
        'gemini/gemini-2.0-flash',
        'gemini/models/gemini-2.5-pro-preview',
      ]) {
        final body = driver.buildRequestBody(
          _buildRequest(
            model,
            reasoningEffort: ReasoningEffort.high,
            temperature: 0.2,
          ),
        );
        final genConfig = body['generationConfig'] as Map<String, dynamic>?;
        expect(genConfig?['temperature'], equals(0.2));
        expect(genConfig?.containsKey('thinkingConfig'), isFalse);
        expect(body.toString(), isNot(contains('thinkingBudget')));
      }
    });

    test('maps Gemini 3+ subfamilies with nearest-shift and coexists with temperature/maxTokens/cachedContent', () {
      final cases = <(String, ReasoningEffort, String)>[
        ('gemini/gemini-3.1-pro-preview', ReasoningEffort.off, 'low'),
        ('gemini/gemini-3.1-pro-preview', ReasoningEffort.medium, 'medium'),
        ('gemini/gemini-3-pro-preview', ReasoningEffort.medium, 'low'), // tie -> low
        ('gemini/gemini-3.0-pro', ReasoningEffort.max, 'high'),
        ('gemini/gemini-3-flash-preview', ReasoningEffort.off, 'minimal'),
        ('gemini/gemini-3.1-flash-lite', ReasoningEffort.minimal, 'minimal'),
        ('gemini/gemini-3.5-flash-lite', ReasoningEffort.max, 'high'),
        ('gemini/gemini-3.6-flash', ReasoningEffort.low, 'low'),
        ('gemini/gemini-3.8-flash', ReasoningEffort.minimal, 'low'),
        ('gemini/gemini-4-carbon', ReasoningEffort.xhigh, 'high'),
        ('gemini/gemini-4-argon', ReasoningEffort.off, 'low'),
        ('gemini/gemini-4-neon', ReasoningEffort.xhigh, 'xhigh'),
        ('gemini/gemini-4-hydrogen', ReasoningEffort.max, 'xhigh'),
        ('gemini/models/gemini-5-preview', ReasoningEffort.off, 'low'),
      ];

      for (final (model, effort, expectedLevel) in cases) {
        final body = driver.buildRequestBody(
          _buildRequest(
            model,
            reasoningEffort: effort,
            temperature: 0.5,
            maxTokens: 2048,
          ),
          cachedContentName: 'cachedContents/abc123',
        );
        expect(body['cachedContent'], equals('cachedContents/abc123'));
        final genConfig = body['generationConfig'] as Map<String, dynamic>;
        expect(genConfig['temperature'], equals(0.5));
        expect(genConfig['maxOutputTokens'], equals(2048));
        expect(
          genConfig['thinkingConfig'],
          equals(<String, dynamic>{'thinkingLevel': expectedLevel}),
          reason: '$model + ${effort.wireValue} -> $expectedLevel',
        );
      }
    });
  });

  group('OllamaDriver /api/show TTL cache & B-04 safe projection [D-1005 §5.4]', () {
    test('offline static family table maps gpt-oss, qwen3.8, boolean-only, non-thinking, and unknown safely', () {
      final driver = OllamaDriver.local();

      // gpt-oss -> levels [low, medium, high], supportsFalse: false
      expect(
        driver.buildRequestBody(
          _buildRequest('local-ollama/gpt-oss:20b', reasoningEffort: ReasoningEffort.off),
        )['think'],
        equals('low'),
      );
      expect(
        driver.buildRequestBody(
          _buildRequest('local-ollama/gpt-oss:20b', reasoningEffort: ReasoningEffort.max),
        )['think'],
        equals('high'),
      );

      // qwen3.8 -> levels [off, low, medium, xhigh], supportsFalse: true
      expect(
        driver.buildRequestBody(
          _buildRequest('local-ollama/qwen3.8:32b', reasoningEffort: ReasoningEffort.off),
        )['think'],
        equals(false),
      );
      expect(
        driver.buildRequestBody(
          _buildRequest('local-ollama/qwen3.8:32b', reasoningEffort: ReasoningEffort.high),
        )['think'],
        equals('medium'), // tie: medium(3) vs xhigh(5) -> lower side medium
      );
      expect(
        driver.buildRequestBody(
          _buildRequest('local-ollama/qwen3.8:32b', reasoningEffort: ReasoningEffort.max),
        )['think'],
        equals('xhigh'),
      );

      // boolean-only (gemma4, qwen3.5, deepseek3.1) and unknown model -> never send string
      for (final model in const <String>[
        'local-ollama/gemma4:12b',
        'local-ollama/qwen3.5:14b',
        'local-ollama/deepseek3.1:latest',
        'local-ollama/some-brand-new-model:7b',
      ]) {
        expect(
          driver.buildRequestBody(
            _buildRequest(model, reasoningEffort: ReasoningEffort.off),
          )['think'],
          equals(false),
          reason: '$model off -> false',
        );
        expect(
          driver.buildRequestBody(
            _buildRequest(model, reasoningEffort: ReasoningEffort.high),
          )['think'],
          equals(true),
          reason: '$model high -> true (never string)',
        );
      }

      // non-thinking families -> omit `think`
      for (final model in const <String>[
        'local-ollama/llama3.1:8b',
        'local-ollama/mistral:7b',
        'local-ollama/gemma3:12b',
        'local-ollama/qwen2.5:7b',
        'local-ollama/nomic-embed-text:latest',
      ]) {
        final body = driver.buildRequestBody(
          _buildRequest(model, reasoningEffort: ReasoningEffort.high),
        );
        expect(body.containsKey('think'), isFalse, reason: '$model omits think');
      }
    });

    test('caches /api/show positive result for 10m and negative result for 30s with mock clock', () async {
      var now = DateTime.utc(2026, 12, 1, 12, 0, 0);
      var showCalls = 0;
      var failShow = false;
      final sentThinkValues = <Object?>[];

      final mockClient = MockClient.streaming((request, bodyStream) async {
        final decoded = jsonDecode(
          utf8.decode(await bodyStream.toBytes()),
        ) as Map<String, dynamic>;

        if (request.url.path.endsWith('/api/show')) {
          showCalls++;
          if (failShow) {
            return http.StreamedResponse(
              Stream<List<int>>.value(utf8.encode('error')),
              500,
            );
          }
          final payload = jsonEncode(<String, dynamic>{
            'thinking': <String, dynamic>{
              'values': <Object>[false, 'low', 'medium', 'high'],
            },
          });
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(payload)),
            200,
          );
        }

        if (request.url.path.endsWith('/api/chat')) {
          sentThinkValues.add(decoded['think']);
          final ndjson = '${jsonEncode(<String, dynamic>{
            'message': <String, dynamic>{'role': 'assistant', 'content': 'ok'},
            'done': true,
          })}\n';
          return http.StreamedResponse(
            Stream<List<int>>.value(utf8.encode(ndjson)),
            200,
          );
        }
        fail('Unexpected URL: ${request.url}');
      });

      final driver = OllamaDriver.local(
        baseUrl: 'http://127.0.0.1:11434',
        httpClient: mockClient,
        clock: () => now,
      );

      // 0. reasoningEffort == null must NOT call /api/show
      await driver
          .chatStream(_buildRequest('local-ollama/dyn-model:latest'))
          .drain<void>();
      expect(showCalls, equals(0));
      expect(sentThinkValues.last, isNull);

      // 1. First call with effort probes /api/show -> caches positive for 10m
      await driver
          .chatStream(
            _buildRequest(
              'local-ollama/dyn-model:latest',
              reasoningEffort: ReasoningEffort.off,
            ),
          )
          .drain<void>();
      expect(showCalls, equals(1));
      expect(sentThinkValues.last, equals(false));

      // 2. Within 10m (at +9m59s) -> cache hit, no extra /api/show
      now = now.add(const Duration(minutes: 9, seconds: 59));
      await driver
          .chatStream(
            _buildRequest(
              'local-ollama/dyn-model:latest',
              reasoningEffort: ReasoningEffort.high,
            ),
          )
          .drain<void>();
      expect(showCalls, equals(1));
      expect(sentThinkValues.last, equals('high'));

      // 3. After 10m (at +10m01s) -> expired; simulate /api/show 500 -> negative cache 30s + boolean fallback
      now = now.add(const Duration(seconds: 2));
      failShow = true;
      await driver
          .chatStream(
            _buildRequest(
              'local-ollama/dyn-model:latest',
              reasoningEffort: ReasoningEffort.high,
            ),
          )
          .drain<void>();
      expect(showCalls, equals(2));
      expect(sentThinkValues.last, equals(true)); // unknown model safe boolean fallback

      // 4. Within 30s negative TTL (at +20s) -> negative cache hit, no extra /api/show
      now = now.add(const Duration(seconds: 20));
      failShow = false;
      await driver
          .chatStream(
            _buildRequest(
              'local-ollama/dyn-model:latest',
              reasoningEffort: ReasoningEffort.high,
            ),
          )
          .drain<void>();
      expect(showCalls, equals(2));
      expect(sentThinkValues.last, equals(true));

      // 5. After 30s negative TTL (at +31s) -> re-probes /api/show and recovers string levels
      now = now.add(const Duration(seconds: 11));
      await driver
          .chatStream(
            _buildRequest(
              'local-ollama/dyn-model:latest',
              reasoningEffort: ReasoningEffort.medium,
            ),
          )
          .drain<void>();
      expect(showCalls, equals(3));
      expect(sentThinkValues.last, equals('medium'));
    });
  });

  group('NousPortalDriver & LocalOpenAiCompatDriver reasoning_effort [D-1005 §5.5]', () {
    test('emits top-level reasoning_effort (off -> "none") when specified', () {
      final nous = NousPortalDriver(apiKey: 'k');
      expect(
        nous.buildRequestBody(
          _buildRequest('nous-portal/Hermes-4-70B', reasoningEffort: ReasoningEffort.off),
        )['reasoning_effort'],
        equals('none'),
      );
      expect(
        nous.buildRequestBody(
          _buildRequest('nous-portal/Hermes-4-70B', reasoningEffort: ReasoningEffort.high),
        )['reasoning_effort'],
        equals('high'),
      );

      final compat = LocalOpenAiCompatDriver(baseUrl: 'http://127.0.0.1:8080');
      expect(
        compat.buildRequestBody(
          _buildRequest('openai-compat/local-qwen', reasoningEffort: ReasoningEffort.off),
        )['reasoning_effort'],
        equals('none'),
      );
      expect(
        compat.buildRequestBody(
          _buildRequest('openai-compat/local-qwen', reasoningEffort: ReasoningEffort.xhigh),
        )['reasoning_effort'],
        equals('xhigh'),
      );
    });
  });
}
