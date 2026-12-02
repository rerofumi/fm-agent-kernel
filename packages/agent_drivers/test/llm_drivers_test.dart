import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('OllamaDriver URL normalization [D-008], OM-07', () {
    test('normalizes 0.0.0.0, [::], trailing slashes, and /v1 suffixes to /api/chat', () {
      expect(
        OllamaDriver.normalizeChatEndpoint('http://192.168.0.5:11434/v1')
            .toString(),
        equals('http://192.168.0.5:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('http://192.168.0.5:11434/v1/')
            .toString(),
        equals('http://192.168.0.5:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('http://localhost:11434/').toString(),
        equals('http://localhost:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('0.0.0.0').toString(),
        equals('http://127.0.0.1:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('0.0.0.0:11434').toString(),
        equals('http://127.0.0.1:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('http://0.0.0.0:11434/v1').toString(),
        equals('http://127.0.0.1:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('[::]').toString(),
        equals('http://127.0.0.1:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('http://[::]:11434/v1/').toString(),
        equals('http://127.0.0.1:11434/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('https://ollama.com').toString(),
        equals('https://ollama.com/api/chat'),
      );
      expect(
        OllamaDriver.normalizeChatEndpoint('https://ollama.com/v1/').toString(),
        equals('https://ollama.com/api/chat'),
      );
    });
  });

  group('OllamaDriver local-ollama & ollama-cloud [D-008]', () {
    late HttpServer server;
    late String baseUrl;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://${server.address.address}:${server.port}/v1';
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('streams NDJSON thoughts, text, object-typed tool_calls, and prompt_eval_cached_count', () async {
      Map<String, dynamic>? capturedRequest;
      String? capturedPath;

      server.listen((req) async {
        capturedPath = req.uri.path;
        capturedRequest = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;

        req.response.statusCode = 200;
        req.response.headers.contentType =
            ContentType('application', 'x-ndjson');
        req.response.write(
          '${jsonEncode(<String, dynamic>{
                'message': <String, dynamic>{
                  'role': 'assistant',
                  'thinking': 'Checking ',
                  'content': '',
                },
                'done': false,
              })}\n',
        );
        req.response.write(
          '${jsonEncode(<String, dynamic>{
                'message': <String, dynamic>{
                  'role': 'assistant',
                  'content': 'Hello ',
                },
                'done': false,
              })}\n',
        );
        req.response.write(
          '${jsonEncode(<String, dynamic>{
                'message': <String, dynamic>{
                  'role': 'assistant',
                  'content': 'world',
                  'tool_calls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'call_99',
                      'function': <String, dynamic>{
                        'name': 'sys_read_lines',
                        'arguments': <String, dynamic>{
                          'path': '/workspace/a.dart',
                          'startLine': 1,
                        },
                      },
                    },
                  ],
                },
                'done': false,
              })}\n',
        );
        req.response.write(
          '${jsonEncode(<String, dynamic>{
                'done': true,
                'done_reason': 'stop',
                'prompt_eval_count': 540,
                'prompt_eval_cached_count': 535,
                'eval_count': 24,
              })}\n',
        );
        await req.response.close();
      });

      final memory = _buildMemoryWithToolHistory();
      final projected = const CanonicalIrProjector().project(
        memory,
        targetProvider: 'local-ollama',
        targetModel: 'gemma4:12b',
      );

      final driver = OllamaDriver.local(baseUrl: baseUrl, keepAlive: '15m');
      addTearDown(driver.close);

      final events = await driver
          .chatStream(
            LlmChatRequest(
              sessionId: 'sess_1',
              sessionUuid: 'uuid_1',
              model: const ModelIdentifier(
                provider: LlmProviderId.localOllama,
                modelName: 'gemma4:12b',
              ),
              prompt: projected,
            ),
          )
          .toList();

      expect(capturedPath, equals('/api/chat'));
      expect(capturedRequest!['keep_alive'], equals('15m'));
      expect(capturedRequest!['stream'], isTrue);

      final wireMessages =
          (capturedRequest!['messages'] as List<dynamic>).cast<Map<String, dynamic>>();
      final assistantMsg =
          wireMessages.firstWhere((m) => m['role'] == 'assistant');
      final assistantTc = (assistantMsg['tool_calls'] as List<dynamic>).first
          as Map<String, dynamic>;
      // Native /api/chat requires arguments to be a JSON object, not a string.
      expect(assistantTc['function']['arguments'], isA<Map<String, dynamic>>());
      expect(
        assistantTc['id'],
        matches(RegExp(r'^[a-zA-Z0-9]{9}$')),
      );

      final toolMsg = wireMessages.firstWhere((m) => m['role'] == 'tool');
      expect(toolMsg['tool_name'], equals('sys_glob'));
      expect(toolMsg['tool_call_id'], equals(assistantTc['id']));

      expect(events.whereType<LlmThoughtDelta>().single.text, equals('Checking '));
      expect(
        events.whereType<LlmTextDelta>().map((e) => e.text).join(),
        equals('Hello world'),
      );
      final tcEvent = events.whereType<LlmToolCallEvent>().single;
      expect(tcEvent.toolCall.name, equals('sys_read_lines'));
      expect(tcEvent.toolCall.arguments['path'], equals('/workspace/a.dart'));

      final done = events.whereType<LlmDoneEvent>().single.response;
      expect(done.usage.promptTokens, equals(540));
      expect(done.usage.cachedTokens, equals(535));
      expect(done.usage.completionTokens, equals(24));
      expect(done.usage.cacheHitRate, equals(0.9907));
    });

    test('ollama-cloud rejects missing OLLAMA_API_KEY with EPROVIDER before HTTP call and sends Bearer when set', () async {
      var hitCount = 0;
      String? seenAuthHeader;
      server.listen((req) async {
        hitCount += 1;
        seenAuthHeader = req.headers.value(HttpHeaders.authorizationHeader);
        req.response.statusCode = 200;
        req.response.write(
          '${jsonEncode(<String, dynamic>{
                'message': <String, dynamic>{'role': 'assistant', 'content': 'cloud ok'},
                'done': true,
                'prompt_eval_count': 10,
                'eval_count': 2,
              })}\n',
        );
        await req.response.close();
      });

      final emptyEnv = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        currentDirectoryPath: Directory.systemTemp.path,
      );
      final missingDriver = OllamaDriver.cloud(
        baseUrl: baseUrl,
        envLoader: emptyEnv,
      );
      addTearDown(missingDriver.close);

      await expectLater(
        missingDriver
            .chatStream(
              LlmChatRequest(
                sessionId: 's',
                sessionUuid: 'u',
                model: const ModelIdentifier(
                  provider: LlmProviderId.ollamaCloud,
                  modelName: 'gpt-oss:120b',
                ),
                prompt: _simplePrompt(),
              ),
            )
            .toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'MISSING_API_KEY'),
        ),
      );
      expect(hitCount, equals(0));

      final validDriver = OllamaDriver.cloud(
        baseUrl: baseUrl,
        apiKey: 'ollama_secret_token_xyz',
      );
      addTearDown(validDriver.close);

      final events = await validDriver
          .chatStream(
            LlmChatRequest(
              sessionId: 's',
              sessionUuid: 'u',
              model: const ModelIdentifier(
                provider: LlmProviderId.ollamaCloud,
                modelName: 'gpt-oss:120b',
              ),
              prompt: _simplePrompt(),
            ),
          )
          .toList();
      expect(hitCount, equals(1));
      expect(seenAuthHeader, equals('Bearer ollama_secret_token_xyz'));
      final done = events.whereType<LlmDoneEvent>().single.response;
      expect(done.content, equals('cloud ok'));
      // When prompt_eval_cached_count is omitted by cloud, cachedTokens remains null.
      expect(done.usage.cachedTokens, isNull);
    });
  });

  group('OpenRouterDriver [D-009]', () {
    late HttpServer server;
    late String baseUrl;

    setUp(() async {
      server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      baseUrl = 'http://${server.address.address}:${server.port}/api/v1';
    });

    tearDown(() async {
      await server.close(force: true);
    });

    test('injects Sticky Routing headers/body and cache_control strictly for anthropic/ models, and joins split SSE tool_calls', () async {
      final capturedHeaders = <String, String?>{};
      final capturedBodies = <Map<String, dynamic>>[];

      server.listen((req) async {
        capturedHeaders['authorization'] =
            req.headers.value(HttpHeaders.authorizationHeader);
        capturedHeaders['x-session-id'] = req.headers.value('x-session-id');
        final body = jsonDecode(await utf8.decoder.bind(req).join())
            as Map<String, dynamic>;
        capturedBodies.add(body);

        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType('text', 'event-stream');
        req.response.write(': OPENROUTER PROCESSING\n\n');
        req.response.write(
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'delta': <String, dynamic>{
                      'reasoning': 'Thinking...',
                      'reasoning_details': <Map<String, dynamic>>[
                        <String, dynamic>{'type': 'thinking', 'sig': 'abc'},
                      ],
                    },
                  },
                ],
              })}\n\n',
        );
        req.response.write(
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'delta': <String, dynamic>{
                      'tool_calls': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'index': 0,
                          'id': 'toolu_01abc',
                          'function': <String, dynamic>{
                            'name': 'sys_grep',
                            'arguments': '{"pat',
                          },
                        },
                      ],
                    },
                  },
                ],
              })}\n\n',
        );
        req.response.write(
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'finish_reason': 'tool_calls',
                    'delta': <String, dynamic>{
                      'tool_calls': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'index': 0,
                          'function': <String, dynamic>{
                            'arguments': 'tern":"main"}',
                          },
                        },
                      ],
                    },
                  },
                ],
              })}\n\n',
        );
        req.response.write(
          'data: ${jsonEncode(<String, dynamic>{
                'choices': const <dynamic>[],
                'usage': <String, dynamic>{
                  'prompt_tokens': 2000,
                  'completion_tokens': 40,
                  'total_tokens': 2040,
                  'cost': 0.00412,
                  'cache_discount': -0.0015,
                  'prompt_tokens_details': <String, dynamic>{
                    'cached_tokens': 1500,
                    'cache_write_tokens': 250,
                  },
                },
              })}\n\n',
        );
        req.response.write('data: [DONE]\n\n');
        await req.response.close();
      });

      final driver = OpenRouterDriver(
        baseUrl: baseUrl,
        apiKey: 'sk-or-v1-testsecret9999',
      );
      addTearDown(driver.close);

      final memory = _buildMemoryWithToolHistory();
      final anthropicPrompt = const CanonicalIrProjector().project(
        memory,
        targetProvider: 'openrouter',
        targetModel: 'anthropic/claude-sonnet-4',
      );

      final events = await driver
          .chatStream(
            LlmChatRequest(
              sessionId: 'sess_or',
              sessionUuid: 'sticky-uuid-42',
              model: const ModelIdentifier(
                provider: LlmProviderId.openRouter,
                modelName: 'anthropic/claude-sonnet-4',
              ),
              prompt: anthropicPrompt,
            ),
          )
          .toList();

      expect(capturedHeaders['x-session-id'], equals('sticky-uuid-42'));
      expect(
        capturedHeaders['authorization'],
        equals('Bearer sk-or-v1-testsecret9999'),
      );

      final claudeBody = capturedBodies.first;
      expect(claudeBody['session_id'], equals('sticky-uuid-42'));
      expect(
        claudeBody['cache_control'],
        equals(<String, dynamic>{'type': 'ephemeral'}),
      );
      final claudeMsgs =
          (claudeBody['messages'] as List<dynamic>).cast<Map<String, dynamic>>();
      // Top-level cache_control keeps all message contents as plain Strings.
      for (final m in claudeMsgs) {
        expect(m['content'], isA<String>());
      }

      // Non-anthropic model must NOT inject cache_control.
      final openaiPrompt = const CanonicalIrProjector().project(
        memory,
        targetProvider: 'openrouter',
        targetModel: 'openai/gpt-4o',
      );
      final openaiBody = driver.buildRequestBody(
        LlmChatRequest(
          sessionId: 'sess_or',
          sessionUuid: 'sticky-uuid-42',
          model: const ModelIdentifier(
            provider: LlmProviderId.openRouter,
            modelName: 'openai/gpt-4o',
          ),
          prompt: openaiPrompt,
        ),
      );
      expect(openaiBody.containsKey('cache_control'), isFalse);
      for (final m in openaiBody['messages'] as List<dynamic>) {
        expect((m as Map<String, dynamic>)['content'], isA<String>());
      }

      // Verify joined tool call and usage extraction.
      final tc = events.whereType<LlmToolCallEvent>().single.toolCall;
      expect(tc.id, equals('toolu_01abc'));
      expect(tc.name, equals('sys_grep'));
      expect(tc.arguments, equals(<String, dynamic>{'pattern': 'main'}));

      final done = events.whereType<LlmDoneEvent>().single.response;
      expect(done.usage.promptTokens, equals(2000));
      expect(done.usage.completionTokens, equals(40));
      expect(done.usage.cachedTokens, equals(1500));
      expect(done.usage.cacheWriteTokens, equals(250));
      expect(done.usage.costMicroUsd, equals(4120));
      expect(done.usage.cacheDiscountUsd, equals(-0.0015));
      expect(done.rawReasoningDetails, isNotNull);
    });

    test('returns EPROVIDER MISSING_API_KEY when OPENROUTER_API_KEY is unset and masks secrets on HTTP errors/timeout', () async {
      final redactor = SecretRedactor();
      final emptyEnv = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        currentDirectoryPath: Directory.systemTemp.path,
        redactor: redactor,
      );
      final missingKeyDriver = OpenRouterDriver(
        baseUrl: baseUrl,
        envLoader: emptyEnv,
        redactor: redactor,
      );
      addTearDown(missingKeyDriver.close);

      await expectLater(
        missingKeyDriver
            .chatStream(
              LlmChatRequest(
                sessionId: 's',
                sessionUuid: 'u',
                model: const ModelIdentifier(
                  provider: LlmProviderId.openRouter,
                  modelName: 'openai/gpt-4o',
                ),
                prompt: _simplePrompt(),
              ),
            )
            .toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'MISSING_API_KEY'),
        ),
      );

      // HTTP 401 reflecting leaked key in body -> masked to <REDACTED>.
      const secret = 'sk-or-v1-supersecret-leak-check';
      server.listen((req) async {
        final mode = req.headers.value('x-test-mode');
        if (mode == 'timeout') {
          await Future<void>.delayed(const Duration(milliseconds: 300));
          return;
        }
        req.response.statusCode = 401;
        req.response.write('Invalid key: Bearer $secret ($secret)');
        await req.response.close();
      });

      final errDriver = OpenRouterDriver(
        baseUrl: baseUrl,
        apiKey: secret,
        redactor: redactor,
        requestTimeout: const Duration(milliseconds: 80),
      );
      addTearDown(errDriver.close);

      try {
        await errDriver
            .chatStream(
              LlmChatRequest(
                sessionId: 's',
                sessionUuid: 'u',
                model: const ModelIdentifier(
                  provider: LlmProviderId.openRouter,
                  modelName: 'openai/gpt-4o',
                ),
                prompt: _simplePrompt(),
              ),
            )
            .toList();
        fail('Expected LlmDriverException for HTTP 401');
      } on LlmDriverException catch (e) {
        expect(e.error.code, equals(SyscallErrorCode.eprovider));
        expect(e.error.reason, equals('UNAUTHORIZED'));
        expect(e.error.message, isNot(contains(secret)));
        expect(e.error.message, contains(SecretRedactor.redactedToken));
      }
    });

    test('returns ETIMEDOUT when server exceeds requestTimeout', () async {
      server.listen((req) async {
        await Future<void>.delayed(const Duration(milliseconds: 250));
        try {
          await req.response.close();
        } catch (_) {}
      });

      final driver = OpenRouterDriver(
        baseUrl: baseUrl,
        apiKey: 'sk-or-v1-timeout-test-key',
        requestTimeout: const Duration(milliseconds: 40),
      );
      addTearDown(driver.close);

      await expectLater(
        driver
            .chatStream(
              LlmChatRequest(
                sessionId: 's',
                sessionUuid: 'u',
                model: const ModelIdentifier(
                  provider: LlmProviderId.openRouter,
                  modelName: 'openai/gpt-4o',
                ),
                prompt: _simplePrompt(),
              ),
            )
            .toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.etimedout),
        ),
      );
    });

    test('sends default App Attribution headers (HTTP-Referer, X-Title, X-OpenRouter-Title) and supports explicit override or suppression [D-1104]', () async {
      final receivedHeaders = <String, String?>{};
      server.listen((req) async {
        receivedHeaders['http-referer'] = req.headers.value('http-referer');
        receivedHeaders['x-title'] = req.headers.value('x-title');
        receivedHeaders['x-openrouter-title'] =
            req.headers.value('x-openrouter-title');
        req.response.statusCode = 200;
        req.response.headers.contentType = ContentType('text', 'event-stream');
        req.response.write(
          'data: ${jsonEncode(<String, dynamic>{
            'choices': <Map<String, dynamic>>[
              <String, dynamic>{
                'delta': <String, dynamic>{'content': 'ok'},
                'finish_reason': 'stop',
              },
            ],
            'usage': <String, dynamic>{
              'prompt_tokens': 10,
              'completion_tokens': 2,
              'total_tokens': 12,
            },
          })}\n\n',
        );
        req.response.write('data: [DONE]\n\n');
        await req.response.close();
      });

      final req = LlmChatRequest(
        sessionId: 's_attr',
        sessionUuid: 'uuid_attr',
        model: const ModelIdentifier(
          provider: LlmProviderId.openRouter,
          modelName: 'openai/gpt-4o',
        ),
        prompt: _simplePrompt(),
      );

      // (a) Default driver: buildHeaders + actual HTTP request headers.
      final defaultDriver = OpenRouterDriver(
        baseUrl: baseUrl,
        apiKey: 'sk-or-v1-attr-test-key',
      );
      addTearDown(defaultDriver.close);

      final defaultHeaders = defaultDriver.buildHeaders(req, apiKey: 'k');
      expect(
        defaultHeaders['HTTP-Referer'],
        equals(OpenRouterDriver.defaultHttpReferer),
      );
      expect(defaultHeaders['X-Title'], equals('fm-agent-kernel'));
      expect(defaultHeaders['X-OpenRouter-Title'], equals('fm-agent-kernel'));

      await defaultDriver.chatStream(req).toList();
      expect(
        receivedHeaders['http-referer'],
        equals('https://github.com/rerofumi/fm-agent-kernel'),
      );
      expect(receivedHeaders['x-title'], equals('fm-agent-kernel'));
      expect(receivedHeaders['x-openrouter-title'], equals('fm-agent-kernel'));

      // (b) Explicit override with trimming.
      final customDriver = OpenRouterDriver(
        baseUrl: baseUrl,
        apiKey: 'sk-or-v1-attr-test-key',
        httpReferer: '  https://example.com/custom-app  ',
        xTitle: '  Custom App  ',
      );
      addTearDown(customDriver.close);
      final customHeaders = customDriver.buildHeaders(req, apiKey: 'k');
      expect(
        customHeaders['HTTP-Referer'],
        equals('https://example.com/custom-app'),
      );
      expect(customHeaders['X-Title'], equals('Custom App'));
      expect(customHeaders['X-OpenRouter-Title'], equals('Custom App'));

      // (c) Explicit suppression with '', '   ', and null.
      for (final suppressed in <String?>['', '   ', null]) {
        final suppressedDriver = OpenRouterDriver(
          baseUrl: baseUrl,
          apiKey: 'sk-or-v1-attr-test-key',
          httpReferer: suppressed,
          xTitle: suppressed,
        );
        addTearDown(suppressedDriver.close);
        final headers = suppressedDriver.buildHeaders(req, apiKey: 'k');
        expect(headers.containsKey('HTTP-Referer'), isFalse);
        expect(headers.containsKey('X-Title'), isFalse);
        expect(headers.containsKey('X-OpenRouter-Title'), isFalse);
      }
    });

    test('applies GatewayExplicitCachePolicy top-level cache_control and sessionUuid boundaries [D-602]', () {
      // Policy whitelist boundary checks
      const expectedTrue = <String>[
        'anthropic/claude-haiku-4.5',
        'anthropic/claude-sonnet-4',
        'qwen/qwen3-coder-flash',
        'qwen/qwen3-coder-flash:free',
        'qwen/qwen3.7-plus',
        'qwen/qwen3.5-plus',
        'qwen/qwen3-max',
        'qwen/qwen-plus',
        'qwen/qwen-turbo',
      ];
      for (final model in expectedTrue) {
        expect(
          GatewayExplicitCachePolicy.supportsTopLevelCacheControl(model),
          isTrue,
          reason: 'Expected top-level cache_control for $model',
        );
      }

      const expectedFalse = <String>[
        'qwen/qwen3-coder',
        'openai/gpt-4o-mini',
        'openai/gpt-5-mini',
        'deepseek/deepseek-v3.2',
        'google/gemini-2.5-flash',
        'google/gemini-2.5-pro',
        'z-ai/glm-4.7-flash',
        'moonshotai/kimi-k2.5',
        '',
        '   ',
      ];
      for (final model in expectedFalse) {
        expect(
          GatewayExplicitCachePolicy.supportsTopLevelCacheControl(model),
          isFalse,
          reason: 'Expected NO cache_control for $model',
        );
      }

      final driver = OpenRouterDriver(
        baseUrl: baseUrl,
        apiKey: 'sk-or-v1-policy-test',
      );
      addTearDown(driver.close);

      final memory = _buildMemoryWithToolHistory();

      // Explicit cache models get top-level cache_control and plain String content.
      for (final modelName in const <String>[
        'anthropic/claude-haiku-4.5',
        'qwen/qwen3-coder-flash',
        'qwen/qwen3.7-plus',
      ]) {
        final prompt = const CanonicalIrProjector().project(
          memory,
          targetProvider: 'openrouter',
          targetModel: modelName,
        );
        final req = LlmChatRequest(
          sessionId: 'sess_or',
          sessionUuid: 'sticky-uuid-100',
          model: ModelIdentifier(
            provider: LlmProviderId.openRouter,
            modelName: modelName,
          ),
          prompt: prompt,
        );
        final headers = driver.buildHeaders(req, apiKey: 'sk-or-v1-policy-test');
        final body = driver.buildRequestBody(req);
        expect(headers['x-session-id'], equals('sticky-uuid-100'));
        expect(body['session_id'], equals('sticky-uuid-100'));
        expect(
          body['cache_control'],
          equals(<String, dynamic>{'type': 'ephemeral'}),
        );
        for (final msg in body['messages'] as List<dynamic>) {
          expect((msg as Map<String, dynamic>)['content'], isA<String>());
        }
      }

      // Implicit / unsupported models do NOT get cache_control.
      for (final modelName in const <String>[
        'openai/gpt-4o-mini',
        'deepseek/deepseek-v3.2',
        'qwen/qwen3-coder',
        'google/gemini-2.5-flash',
        'z-ai/glm-4.7-flash',
      ]) {
        final req = LlmChatRequest(
          sessionId: 'sess_or',
          sessionUuid: 'sticky-uuid-100',
          model: ModelIdentifier(
            provider: LlmProviderId.openRouter,
            modelName: modelName,
          ),
          prompt: _simplePrompt(),
        );
        final body = driver.buildRequestBody(req);
        expect(body.containsKey('cache_control'), isFalse);
      }

      // Empty or whitespace-only sessionUuid omits x-session-id and session_id.
      for (final blankUuid in const <String>['', '   ']) {
        final req = LlmChatRequest(
          sessionId: 'sess_or',
          sessionUuid: blankUuid,
          model: const ModelIdentifier(
            provider: LlmProviderId.openRouter,
            modelName: 'anthropic/claude-haiku-4.5',
          ),
          prompt: _simplePrompt(),
        );
        final headers = driver.buildHeaders(req, apiKey: 'sk-or-v1-policy-test');
        final body = driver.buildRequestBody(req);
        expect(headers.containsKey('x-session-id'), isFalse);
        expect(body.containsKey('session_id'), isFalse);
        expect(
          body['cache_control'],
          equals(<String, dynamic>{'type': 'ephemeral'}),
        );
      }
    });
  });

  group('LlmEnvLoader & LlmRouter + sys_llm_chat audit integration [D-004], [D-010]', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_env_test_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('resolves process env -> sessionCwd/.agent_os/.env -> Directory.current/.agent_os/.env and registers secrets', () {
      final sessionDir = Directory(p.join(tempRoot.path, 'session_ws'))
        ..createSync(recursive: true);
      final currentDir = Directory(p.join(tempRoot.path, 'current_ws'))
        ..createSync(recursive: true);

      Directory(p.join(sessionDir.path, '.agent_os')).createSync();
      Directory(p.join(currentDir.path, '.agent_os')).createSync();

      File(p.join(currentDir.path, '.agent_os', '.env')).writeAsStringSync('''
# fallback env
OPENROUTER_API_KEY="sk-or-v1-from-cwd-env"
OLLAMA_API_KEY=ollama-from-cwd-env
''');
      File(p.join(sessionDir.path, '.agent_os', '.env')).writeAsStringSync('''
export OPENROUTER_API_KEY='sk-or-v1-from-session-env'
''');

      final redactor = SecretRedactor();
      final loader = LlmEnvLoader(
        processEnvironment: const <String, String>{
          'OLLAMA_HOST': 'http://192.168.0.5:11434/v1',
          'CUSTOM_TOKEN': 'tok_process_override',
        },
        sessionCwd: sessionDir.path,
        currentDirectoryPath: currentDir.path,
        redactor: redactor,
      );

      expect(loader.get('OLLAMA_HOST'), equals('http://192.168.0.5:11434/v1'));
      // sessionCwd/.agent_os/.env overrides Directory.current/.agent_os/.env
      expect(
        loader.get('OPENROUTER_API_KEY'),
        equals('sk-or-v1-from-session-env'),
      );
      // Falls back to Directory.current/.agent_os/.env when absent in higher layers.
      expect(loader.get('OLLAMA_API_KEY'), equals('ollama-from-cwd-env'));
      expect(loader.isConfigured('OPENROUTER_API_KEY'), isTrue);
      expect(loader.toString(), isNot(contains('sk-or-v1')));

      // Registered secrets must be masked everywhere by SecretRedactor.
      expect(
        redactor.redactString('leaked ollama-from-cwd-env and tok_process_override'),
        equals('leaked <REDACTED> and <REDACTED>'),
      );
    });

    test('sys_llm_chat routes to mock Ollama server, forwards stream events, updates quota, and writes llm_io.jsonl', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      server.listen((req) async {
        req.response.statusCode = 200;
        req.response.write(
          '${jsonEncode(<String, dynamic>{
                'message': <String, dynamic>{
                  'role': 'assistant',
                  'content': 'Routed response',
                },
                'done': true,
                'prompt_eval_count': 120,
                'prompt_eval_cached_count': 80,
                'eval_count': 15,
              })}\n',
        );
        await req.response.close();
      });

      final redactor = SecretRedactor();
      final router = LlmRouter.withDefaults(
        localOllamaBaseUrl:
            'http://${server.address.address}:${server.port}/v1',
        redactor: redactor,
        envLoader: LlmEnvLoader(
          processEnvironment: const <String, String>{},
          sessionCwd: tempRoot.path,
          redactor: redactor,
        ),
      );
      final auditLogger = AuditLogger(
        workspaceHostRoot: tempRoot.path,
        sessionId: 'sess_router',
        redactor: redactor,
      );
      final processTable = KernelProcessTable();
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: ResourceQuota.stage1Default,
        namespace: VfsNamespace(workspaceHostRoot: tempRoot.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_router',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'System',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      )..memory.ephemeralSegment.currentUserInput = 'hi';
      processTable.registerProcess(pcb);

      final observed = <LlmStreamEvent>[];
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
        redactor: redactor,
      );
      gate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: auditLogger,
          onStreamEvent: (_, _, event) => observed.add(event),
        ),
      );

      final res = await gate.invoke(
        const SyscallContext(
          pid: 1,
          capHandle: CapHandle('cap_workspace_rw'),
          sessionId: 'sess_router',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'local-ollama/gemma4:12b',
            'turnIndex': 1,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value!['content'], equals('Routed response'));
      expect(pcb.quotaUsage.totalTokensUsed, equals(135));
      expect(observed.whereType<LlmTextDelta>().single.text, equals('Routed response'));

      await auditLogger.flush();
      final llmIoLines =
          File(auditLogger.llmIoLogPath).readAsLinesSync();
      expect(llmIoLines, hasLength(1));
      final record = jsonDecode(llmIoLines.single) as Map<String, dynamic>;
      expect(record['provider'], equals('local-ollama'));
      expect(record['model'], equals('gemma4:12b'));
      expect(record['cachedTokens'], equals(80));
      expect(record['ok'], isTrue);
      expect(record.containsKey('cacheMissWarning'), isFalse);
    });

    test('emits PromptCacheMissWarning on 3 consecutive large-context misses via audit log and stream while continuing inference [D-1102], [D-1103]', () async {
      final tempRoot = Directory.systemTemp.createTempSync('fm_cache_miss_warn_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final usages = <LlmUsageTelemetry>[
        const LlmUsageTelemetry(
          promptTokens: 20000,
          completionTokens: 50,
          cachedTokens: 0,
          cacheWriteTokens: 19996,
          durationMs: 100,
        ),
        const LlmUsageTelemetry(
          promptTokens: 20500,
          completionTokens: 50,
          cachedTokens: 0,
          cacheWriteTokens: 20496,
          durationMs: 100,
        ),
        const LlmUsageTelemetry(
          promptTokens: 21000,
          completionTokens: 50,
          cachedTokens: 0,
          cacheWriteTokens: 20996,
          durationMs: 100,
        ),
      ];
      var callIdx = 0;

      final fakeDriver = _ScriptedStreamDriver(
        providerId: LlmProviderId.openRouter,
        onChat: (_) async* {
          final u = usages[callIdx++];
          yield const LlmTextDelta('ok');
          yield LlmDoneEvent(
            LlmChatResponse(content: 'ok', usage: u),
          );
        },
      );

      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{LlmProviderId.openRouter: fakeDriver},
      );
      final redactor = SecretRedactor();
      final auditLogger = AuditLogger(
        workspaceHostRoot: tempRoot.path,
        sessionId: 'sess_miss_warn',
        redactor: redactor,
      );

      final processTable = KernelProcessTable();
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: ResourceQuota.stage1Default,
        namespace: VfsNamespace(workspaceHostRoot: tempRoot.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_miss_warn',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'System',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);

      final doneEvents = <LlmDoneEvent>[];
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
        redactor: redactor,
      );
      gate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: auditLogger,
          onStreamEvent: (_, _, event) {
            if (event is LlmDoneEvent) {
              doneEvents.add(event);
            }
          },
        ),
      );

      for (var step = 1; step <= 3; step++) {
        final res = await gate.invoke(
          const SyscallContext(
            pid: 1,
            capHandle: CapHandle('cap_workspace_rw'),
            sessionId: 'sess_miss_warn',
          ),
          SyscallRequest(
            name: 'sys_llm_chat',
            args: <String, dynamic>{
              'model': 'openrouter/amazon/ergo-1.0',
              'turnIndex': step,
            },
          ),
        );
        expect(res.ok, isTrue);
        final usageMap = res.value!['usage'] as Map<String, dynamic>;
        if (step < 3) {
          expect(usageMap.containsKey('cacheMissWarning'), isFalse);
        } else {
          final warn = usageMap['cacheMissWarning'] as Map<String, dynamic>;
          expect(warn['code'], equals('CONSECUTIVE_PROMPT_CACHE_MISS'));
          expect(warn['consecutiveMisses'], equals(3));
          expect(warn['promptTokens'], equals(21000));
          expect(warn['cacheWriteTokens'], equals(20996));
        }
      }

      expect(doneEvents, hasLength(3));
      expect(doneEvents[0].response.usage.cacheMissWarning, isNull);
      expect(doneEvents[1].response.usage.cacheMissWarning, isNull);
      expect(doneEvents[2].response.usage.cacheMissWarning, isNotNull);
      expect(
        doneEvents[2].response.usage.cacheMissWarning!.consecutiveMisses,
        equals(3),
      );

      await auditLogger.flush();
      final lines = File(auditLogger.llmIoLogPath).readAsLinesSync();
      expect(lines, hasLength(3));
      final rec1 = jsonDecode(lines[0]) as Map<String, dynamic>;
      final rec2 = jsonDecode(lines[1]) as Map<String, dynamic>;
      final rec3 = jsonDecode(lines[2]) as Map<String, dynamic>;
      expect(rec1.containsKey('cacheMissWarning'), isFalse);
      expect(rec2.containsKey('cacheMissWarning'), isFalse);
      final rec3Warn = rec3['cacheMissWarning'] as Map<String, dynamic>;
      expect(rec3Warn['consecutiveMisses'], equals(3));
      expect(rec3Warn['promptTokens'], equals(21000));
    });

    test('does not fire PromptCacheMissWarning on sub-threshold, null cachedTokens, model switch, recovery, or interleaved LLM error [D-1102]', () async {
      final tempRoot = Directory.systemTemp.createTempSync('fm_cache_miss_nofire_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final steps = <({String model, LlmUsageTelemetry? usage, bool fail})>[
        // Sub-threshold 3x
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 16383, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 16383, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 16383, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        // 2 misses + null cachedTokens + 2 misses
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: null, durationMs: 10), fail: false),
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        (model: 'openrouter/amazon/ergo-1.0', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        // Model switch after 2 misses + 1 miss
        (model: 'openrouter/anthropic/claude-sonnet-4', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        // 1 more miss (total 2 on claude) + recovery hit + 1 miss + LLM error + 1 miss (total 2 after hit)
        (model: 'openrouter/anthropic/claude-sonnet-4', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        (model: 'openrouter/anthropic/claude-sonnet-4', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 1000, durationMs: 10), fail: false),
        (model: 'openrouter/anthropic/claude-sonnet-4', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
        (model: 'openrouter/anthropic/claude-sonnet-4', usage: null, fail: true),
        (model: 'openrouter/anthropic/claude-sonnet-4', usage: const LlmUsageTelemetry(promptTokens: 20000, completionTokens: 10, cachedTokens: 0, durationMs: 10), fail: false),
      ];
      var idx = 0;

      final fakeDriver = _ScriptedStreamDriver(
        providerId: LlmProviderId.openRouter,
        onChat: (_) async* {
          final s = steps[idx++];
          if (s.fail) {
            throw const LlmDriverException(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'TRANSIENT',
                message: 'Transient failure',
                recoverable: true,
              ),
            );
          }
          yield LlmDoneEvent(LlmChatResponse(content: 'ok', usage: s.usage!));
        },
      );

      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{LlmProviderId.openRouter: fakeDriver},
      );
      final redactor = SecretRedactor();
      final auditLogger = AuditLogger(
        workspaceHostRoot: tempRoot.path,
        sessionId: 'sess_nofire',
        redactor: redactor,
      );
      final processTable = KernelProcessTable();
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: ResourceQuota.stage1Default,
        namespace: VfsNamespace(workspaceHostRoot: tempRoot.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_nofire',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'System',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
      processTable.registerProcess(pcb);

      final observedWarnings = <PromptCacheMissWarning>[];
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
        redactor: redactor,
      );
      gate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: auditLogger,
          onStreamEvent: (_, _, event) {
            if (event is LlmDoneEvent &&
                event.response.usage.cacheMissWarning != null) {
              observedWarnings.add(event.response.usage.cacheMissWarning!);
            }
          },
        ),
      );

      for (var i = 0; i < steps.length; i++) {
        final res = await gate.invoke(
          const SyscallContext(
            pid: 1,
            capHandle: CapHandle('cap_workspace_rw'),
            sessionId: 'sess_nofire',
          ),
          SyscallRequest(
            name: 'sys_llm_chat',
            args: <String, dynamic>{'model': steps[i].model, 'turnIndex': i},
          ),
        );
        expect(res.ok, equals(!steps[i].fail));
        if (res.ok) {
          final usageMap = res.value!['usage'] as Map<String, dynamic>;
          expect(usageMap.containsKey('cacheMissWarning'), isFalse);
        }
      }
      expect(observedWarnings, isEmpty);
    });

    test('restores ephemeralSegment.dynamicContextSummary on Step 1 Case A failure to prevent duplicate delta on retry [D-1101], RV-003', () async {
      final tempRoot = Directory.systemTemp.createTempSync('fm_case_a_retry_');
      addTearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      final capturedPrompts = <ProjectedPrompt>[];
      var attempt = 0;
      final fakeDriver = _ScriptedStreamDriver(
        providerId: LlmProviderId.openRouter,
        onChat: (req) async* {
          capturedPrompts.add(req.prompt);
          attempt += 1;
          if (attempt == 1) {
            throw const LlmDriverException(
              SyscallError(
                code: SyscallErrorCode.etimedout,
                reason: 'TIMEOUT',
                message: 'Simulated timeout',
                recoverable: true,
              ),
            );
          }
          yield LlmDoneEvent(
            LlmChatResponse(
              content: 'Recovered',
              usage: const LlmUsageTelemetry(
                promptTokens: 100,
                completionTokens: 10,
                durationMs: 10,
              ),
            ),
          );
        },
      );

      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{LlmProviderId.openRouter: fakeDriver},
      );
      final redactor = SecretRedactor();
      final auditLogger = AuditLogger(
        workspaceHostRoot: tempRoot.path,
        sessionId: 'sess_retry',
        redactor: redactor,
      );
      final processTable = KernelProcessTable();
      final memory = VirtualContextMemory(
        sessionId: 'sess_retry',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'System',
          tools: const <SyscallToolSchema>[],
        ),
      );
      memory.appendUserTurn('Turn 1');
      final cleanPage = memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'c1',
          toolName: 'sys_read_lines',
          content: 'v1',
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.workspaceFile,
          syscallName: 'sys_read_lines',
          replayArgs: const <String, dynamic>{'path': '/workspace/a.dart'},
          virtualPath: '/workspace/a.dart',
          startLine: 1,
          endLine: 1,
          readSha256: '11111111111111111111111111111111',
        ),
      );
      cleanPage.freshness = PageFreshnessStatus.stale;
      memory.ephemeralSegment.dynamicContextSummary = '[Original Dynamic]';
      memory.ephemeralSegment.currentUserInput = 'Next user prompt';

      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: ResourceQuota.stage1Default,
        namespace: VfsNamespace(workspaceHostRoot: tempRoot.path),
        memory: memory,
      );
      processTable.registerProcess(pcb);

      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
        redactor: redactor,
      );
      gate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: auditLogger,
        ),
      );

      // Attempt 1 fails -> dynamicContextSummary must be restored, notified state not committed.
      final res1 = await gate.invoke(
        const SyscallContext(
          pid: 1,
          capHandle: CapHandle('cap_workspace_rw'),
          sessionId: 'sess_retry',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openrouter/amazon/ergo-1.0',
            'turnIndex': 1,
          },
        ),
      );
      expect(res1.ok, isFalse);
      expect(
        memory.ephemeralSegment.dynamicContextSummary,
        equals('[Original Dynamic]'),
      );
      expect(memory.notifiedPageDirectoryStates, isEmpty);

      // Attempt 2 succeeds -> delta appears exactly once (no duplication).
      final res2 = await gate.invoke(
        const SyscallContext(
          pid: 1,
          capHandle: CapHandle('cap_workspace_rw'),
          sessionId: 'sess_retry',
        ),
        SyscallRequest(
          name: 'sys_llm_chat',
          args: const <String, dynamic>{
            'model': 'openrouter/amazon/ergo-1.0',
            'turnIndex': 1,
          },
        ),
      );
      expect(res2.ok, isTrue);
      expect(capturedPrompts, hasLength(2));
      final tail2 = capturedPrompts[1].messages.last.content;
      expect(
        '[Context Page Directory Update]'.allMatches(tail2).length,
        equals(1),
      );
      expect(
        '[Original Dynamic]'.allMatches(tail2).length,
        equals(1),
      );
      expect(memory.notifiedPageDirectoryStates.containsKey(cleanPage.pageId), isTrue);
    });
  });
}

class _ScriptedStreamDriver implements LlmDriver {
  _ScriptedStreamDriver({
    required this.providerId,
    required this.onChat,
  });

  @override
  final LlmProviderId providerId;
  final Stream<LlmStreamEvent> Function(LlmChatRequest request) onChat;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) =>
      onChat(request);
}

VirtualContextMemory _buildMemoryWithToolHistory() {
  final memory = VirtualContextMemory(
    sessionId: 'sess_1',
    systemInstruction: PinnedSystemInstruction(
      instruction: 'Pinned System Prompt',
      tools: <SyscallToolSchema>[
        SyscallToolSchema(
          name: 'sys_glob',
          description: 'Glob',
          parametersJsonSchema: const <String, dynamic>{'type': 'object'},
        ),
      ],
    ),
  );
  memory.appendUserTurn('Find dart files');
  memory.appendAssistantTurn(
    CanonicalAssistantTurn(
      originProvider: 'openrouter',
      originModel: 'anthropic/claude-sonnet-4',
      content: '',
      toolCalls: <CanonicalToolCall>[
        CanonicalToolCall(
          canonicalCallId: 'sc_0001',
          name: 'sys_glob',
          arguments: const <String, dynamic>{'pattern': '**/*.dart'},
        ),
      ],
    ),
  );
  memory.appendToolResultTurn(
    const CanonicalToolResultTurn(
      canonicalCallId: 'sc_0001',
      toolName: 'sys_glob',
      content: '{"matches":["lib/a.dart"]}',
    ),
  );
  memory.ephemeralSegment.currentUserInput = 'Now inspect a.dart';
  return memory;
}

ProjectedPrompt _simplePrompt() {
  final memory = VirtualContextMemory(
    sessionId: 's',
    systemInstruction: PinnedSystemInstruction(
      instruction: 'System',
      tools: const <SyscallToolSchema>[],
    ),
  )..ephemeralSegment.currentUserInput = 'Hello';
  return const CanonicalIrProjector().project(
    memory,
    targetProvider: 'openrouter',
    targetModel: 'openai/gpt-4o',
  );
}
