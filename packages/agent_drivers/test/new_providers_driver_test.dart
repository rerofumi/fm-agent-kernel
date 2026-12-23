import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

typedef _MockHandler = Future<http.StreamedResponse> Function(
  http.BaseRequest request,
  String bodyText,
);

class _CapturedRequest {
  _CapturedRequest({
    required this.method,
    required this.uri,
    required this.headers,
    required this.bodyText,
  });

  final String method;
  final Uri uri;
  final Map<String, String> headers;
  final String bodyText;

  Map<String, dynamic> get jsonBody =>
      jsonDecode(bodyText) as Map<String, dynamic>;
}

class _MockHttpClient extends http.BaseClient {
  _MockHttpClient(this._handler);

  final _MockHandler _handler;
  final List<_CapturedRequest> requests = <_CapturedRequest>[];

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    final bytes = await request.finalize().toBytes();
    final bodyText = utf8.decode(bytes);
    requests.add(
      _CapturedRequest(
        method: request.method,
        uri: request.url,
        headers: Map<String, String>.from(request.headers),
        bodyText: bodyText,
      ),
    );
    return _handler(request, bodyText);
  }
}

http.StreamedResponse _sseResponse(
  List<String> lines, {
  int statusCode = 200,
}) {
  final payload = '${lines.join('\n')}\n';
  return http.StreamedResponse(
    Stream<List<int>>.value(utf8.encode(payload)),
    statusCode,
    headers: const <String, String>{'content-type': 'text/event-stream'},
  );
}

http.StreamedResponse _jsonResponse(
  Object body, {
  int statusCode = 200,
}) {
  return http.StreamedResponse(
    Stream<List<int>>.value(utf8.encode(jsonEncode(body))),
    statusCode,
    headers: const <String, String>{'content-type': 'application/json'},
  );
}

ProjectedPrompt _simplePrompt({
  List<SyscallToolSchema> tools = const <SyscallToolSchema>[],
  List<ProjectedMessage>? extraMessages,
}) {
  return ProjectedPrompt(
    messages: <ProjectedMessage>[
      ProjectedMessage(
        role: ProjectedRole.system,
        content: 'You are a helpful kernel assistant.',
        segmentIndex: 0,
      ),
      ProjectedMessage(
        role: ProjectedRole.user,
        content: 'Hello',
        segmentIndex: 2,
      ),
      ...?extraMessages,
    ],
    tools: tools,
  );
}

Future<LlmChatResponse> _collectDone(Stream<LlmStreamEvent> stream) async {
  LlmChatResponse? done;
  await for (final event in stream) {
    if (event is LlmDoneEvent) {
      done = event.response;
    }
  }
  return done!;
}

void main() {
  group('OpenAiDriver (/v1/responses) [D-402], [D-403]', () {
    test('uses /v1/responses with instructions, max_output_tokens, temperature, and extracts cached_tokens for non-reasoning model', () async {
      final client = _MockHttpClient((req, body) async {
        return _sseResponse(<String>[
          'event: response.output_text.delta',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.output_text.delta',
                'delta': 'Hi ',
              })}',
          'event: response.output_text.delta',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.output_text.delta',
                'delta': 'there!',
              })}',
          'event: response.completed',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.completed',
                'response': <String, dynamic>{
                  'id': 'resp_1',
                  'status': 'completed',
                  'output': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'msg_1',
                      'type': 'message',
                      'role': 'assistant',
                      'content': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'type': 'output_text',
                          'text': 'Hi there!',
                        },
                      ],
                    },
                  ],
                  'usage': <String, dynamic>{
                    'input_tokens': 20,
                    'output_tokens': 5,
                    'total_tokens': 25,
                    'input_tokens_details': <String, dynamic>{
                      'cached_tokens': 12,
                    },
                  },
                },
              })}',
        ]);
      });

      final driver = OpenAiDriver(
        apiKey: 'sk-openai-secret-123',
        httpClient: client,
      );
      final req = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'gpt-4o',
        ),
        prompt: _simplePrompt(),
        temperature: 0.3,
        maxTokens: 256,
        stream: true,
      );

      final done = await _collectDone(driver.chatStream(req));
      expect(done.content, equals('Hi there!'));
      expect(done.usage.promptTokens, equals(20));
      expect(done.usage.completionTokens, equals(5));
      expect(done.usage.totalTokens, equals(25));
      expect(done.usage.cachedTokens, equals(12));
      expect(done.rawReasoningDetails, isNull);

      final sent = client.requests.single;
      expect(sent.uri.toString(), equals('https://api.openai.com/v1/responses'));
      expect(sent.headers['Authorization'], equals('Bearer sk-openai-secret-123'));
      expect(sent.jsonBody['store'], isFalse);
      expect(sent.jsonBody['stream'], isTrue);
      expect(sent.jsonBody['instructions'], equals('You are a helpful kernel assistant.'));
      expect(sent.jsonBody['max_output_tokens'], equals(256));
      expect(sent.jsonBody.containsKey('max_tokens'), isFalse);
      expect(sent.jsonBody.containsKey('max_completion_tokens'), isFalse);
      expect(sent.jsonBody.containsKey('stream_options'), isFalse);
      expect(sent.jsonBody.containsKey('include'), isFalse);
      expect(sent.jsonBody['temperature'], equals(0.3));
    });

    test('supports function tools + reasoning for o-series, gpt-5, and gpt-6.1-terra via /v1/responses', () async {
      final client = _MockHttpClient((req, body) async {
        return _sseResponse(<String>[
          'event: response.reasoning_summary_text.delta',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.reasoning_summary_text.delta',
                'delta': 'Inspecting README.md first.',
              })}',
          'event: response.output_item.added',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.output_item.added',
                'output_index': 1,
                'item': <String, dynamic>{
                  'id': 'fc_123',
                  'type': 'function_call',
                  'call_id': 'call_abc',
                  'name': 'fs_read',
                  'arguments': '',
                },
              })}',
          'event: response.function_call_arguments.delta',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.function_call_arguments.delta',
                'output_index': 1,
                'item_id': 'fc_123',
                'delta': '{"path":',
              })}',
          'event: response.function_call_arguments.delta',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.function_call_arguments.delta',
                'output_index': 1,
                'item_id': 'fc_123',
                'delta': '"README.md"}',
              })}',
          'event: response.output_item.done',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.output_item.done',
                'output_index': 1,
                'item': <String, dynamic>{
                  'id': 'fc_123',
                  'type': 'function_call',
                  'call_id': 'call_abc',
                  'name': 'fs_read',
                  'arguments': '{"path":"README.md"}',
                  'status': 'completed',
                },
              })}',
          'event: response.completed',
          'data: ${jsonEncode(<String, dynamic>{
                'type': 'response.completed',
                'response': <String, dynamic>{
                  'id': 'resp_2',
                  'status': 'completed',
                  'output': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'rs_01',
                      'type': 'reasoning',
                      'summary': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'type': 'summary_text',
                          'text': 'Inspecting README.md first.',
                        },
                      ],
                      'encrypted_content': 'enc_blob_xyz',
                    },
                    <String, dynamic>{
                      'id': 'fc_123',
                      'type': 'function_call',
                      'call_id': 'call_abc',
                      'name': 'fs_read',
                      'arguments': '{"path":"README.md"}',
                      'status': 'completed',
                    },
                  ],
                  'usage': <String, dynamic>{
                    'input_tokens': 40,
                    'output_tokens': 15,
                    'total_tokens': 55,
                  },
                },
              })}',
        ]);
      });

      final tools = <SyscallToolSchema>[
        SyscallToolSchema(
          name: 'fs_read',
          description: 'Read a workspace file.',
          parametersJsonSchema: const <String, dynamic>{
            'type': 'object',
            'properties': <String, dynamic>{
              'path': <String, dynamic>{'type': 'string'},
            },
            'required': <String>['path'],
          },
        ),
      ];

      final driver = OpenAiDriver(apiKey: 'sk-test', httpClient: client);
      for (final modelName in const <String>[
        'o3-mini',
        'gpt-5',
        'o1-preview',
        'o4-mini',
        'gpt-6.1-terra',
      ]) {
        final req = LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'u1',
          model: ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: modelName,
          ),
          prompt: _simplePrompt(tools: tools),
          temperature: 0.7,
          maxTokens: 1024,
          stream: true,
        );
        final done = await _collectDone(driver.chatStream(req));
        expect(done.thoughtText, equals('Inspecting README.md first.'));
        expect(done.finishReason, equals('tool_calls'));
        expect(done.toolCalls.single.id, equals('call_abc'));
        expect(done.toolCalls.single.name, equals('fs_read'));
        expect(
          done.toolCalls.single.arguments,
          equals(<String, dynamic>{'path': 'README.md'}),
        );
        expect(done.rawReasoningDetails, isA<Map<String, dynamic>>());
      }

      expect(client.requests, hasLength(5));
      for (final sent in client.requests) {
        expect(sent.uri.path, equals('/v1/responses'));
        expect(sent.jsonBody['store'], isFalse);
        expect(sent.jsonBody['max_output_tokens'], equals(1024));
        expect(sent.jsonBody.containsKey('max_tokens'), isFalse);
        expect(sent.jsonBody.containsKey('max_completion_tokens'), isFalse);
        expect(sent.jsonBody.containsKey('temperature'), isFalse);
        expect(
          sent.jsonBody['include'],
          equals(const <String>['reasoning.encrypted_content']),
        );
        final sentTools = sent.jsonBody['tools'] as List<dynamic>;
        expect(sentTools.single, equals(<String, dynamic>{
          'type': 'function',
          'name': 'fs_read',
          'description': 'Read a workspace file.',
          'parameters': <String, dynamic>{
            'type': 'object',
            'properties': <String, dynamic>{
              'path': <String, dynamic>{'type': 'string'},
            },
            'required': <String>['path'],
          },
          'strict': false,
        }));
      }
    });

    test('replays verbatim reasoning.encrypted_content output and aligns normalized call_id on same-model turn, and strips on model switch', () {
      final driver = OpenAiDriver(apiKey: 'sk-test');
      addTearDown(driver.close);

      final memory = VirtualContextMemory(
        sessionId: 'sess-openai-1',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'System prompt.',
          tools: const <SyscallToolSchema>[],
        ),
      );
      memory.appendUserTurn('Read README.md');
      memory.appendAssistantTurn(
        CanonicalAssistantTurn(
          originProvider: LlmProviderId.openai.id,
          originModel: 'gpt-6.1-terra',
          content: '',
          thoughtText: 'Need to read README.md',
          rawReasoningDetails: <String, dynamic>{
            'format': OpenAiDriver.reasoningDetailsFormat,
            'output': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'rs_01',
                'type': 'reasoning',
                'summary': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'type': 'summary_text',
                    'text': 'Need to read README.md',
                  },
                ],
                'encrypted_content': 'enc_payload_exact',
              },
              <String, dynamic>{
                'id': 'fc_01',
                'type': 'function_call',
                'call_id': 'call_orig_999',
                'name': 'fs_read',
                'arguments': '{"path":"README.md"}',
              },
            ],
          },
          toolCalls: <CanonicalToolCall>[
            CanonicalToolCall(
              canonicalCallId: 'call_orig_999',
              name: 'fs_read',
              arguments: const <String, dynamic>{'path': 'README.md'},
            ),
          ],
        ),
      );
      memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'call_orig_999',
          toolName: 'fs_read',
          content: '# Title',
        ),
      );

      const projector = CanonicalIrProjector();

      // 1) Same model (gpt-6.1-terra): replays reasoning item + aligns function_call_output call_id
      final samePrompt = projector.project(
        memory,
        targetProvider: LlmProviderId.openai.id,
        targetModel: 'gpt-6.1-terra',
      );
      final sameBody = driver.buildRequestBody(
        LlmChatRequest(
          sessionId: 'sess-openai-1',
          sessionUuid: 'uuid-1',
          model: const ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-6.1-terra',
          ),
          prompt: samePrompt,
        ),
      );
      final sameInput = sameBody['input'] as List<dynamic>;
      expect(sameInput, hasLength(4));
      expect((sameInput[0] as Map)['role'], equals('user'));
      expect((sameInput[1] as Map)['type'], equals('reasoning'));
      expect((sameInput[1] as Map)['id'], equals('rs_01'));
      expect((sameInput[1] as Map)['encrypted_content'], equals('enc_payload_exact'));
      expect((sameInput[2] as Map)['type'], equals('function_call'));
      expect((sameInput[2] as Map)['id'], equals('fc_01'));
      expect((sameInput[2] as Map)['call_id'], equals('call_orig_999'));
      expect((sameInput[3] as Map)['type'], equals('function_call_output'));
      expect((sameInput[3] as Map)['call_id'], equals('call_orig_999'));
      expect((sameInput[3] as Map)['output'], equals('# Title'));

      // 2) Different OpenAI model (gpt-4o): CanonicalIrProjector strips rawReasoningDetails
      final diffPrompt = projector.project(
        memory,
        targetProvider: LlmProviderId.openai.id,
        targetModel: 'gpt-4o',
      );
      final diffBody = driver.buildRequestBody(
        LlmChatRequest(
          sessionId: 'sess-openai-1',
          sessionUuid: 'uuid-1',
          model: const ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-4o',
          ),
          prompt: diffPrompt,
        ),
      );
      final diffInput = diffBody['input'] as List<dynamic>;
      expect(diffInput, hasLength(3));
      expect((diffInput[1] as Map)['type'], equals('function_call'));
      expect((diffInput[2] as Map)['type'], equals('function_call_output'));
      expect(
        (diffInput[2] as Map)['call_id'],
        equals((diffInput[1] as Map)['call_id']),
      );
      expect(diffBody.containsKey('include'), isFalse);
    });

    test('supports non-streaming /v1/responses and endpoint normalization', () async {
      final client = _MockHttpClient((req, body) async {
        return _jsonResponse(<String, dynamic>{
          'id': 'resp_ns',
          'status': 'completed',
          'output': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'msg_ns',
              'type': 'message',
              'role': 'assistant',
              'content': <Map<String, dynamic>>[
                <String, dynamic>{'type': 'output_text', 'text': 'Done!'},
              ],
            },
          ],
          'usage': <String, dynamic>{
            'input_tokens': 10,
            'output_tokens': 2,
            'total_tokens': 12,
          },
        });
      });

      final driver = OpenAiDriver(
        baseUrl: 'https://proxy.example.com/v1/chat/completions',
        apiKey: 'sk-test',
        httpClient: client,
      );
      expect(
        driver.resolveEndpoint().toString(),
        equals('https://proxy.example.com/v1/responses'),
      );

      final done = await _collectDone(
        driver.chatStream(
          LlmChatRequest(
            sessionId: 's1',
            sessionUuid: 'u1',
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-4o-mini',
            ),
            prompt: _simplePrompt(),
            stream: false,
          ),
        ),
      );
      expect(done.content, equals('Done!'));
      expect(done.usage.promptTokens, equals(10));
      expect(done.usage.completionTokens, equals(2));
    });

    test('maps HTTP errors to EPROVIDER and redacts API key', () async {
      const secret = 'sk-openai-very-secret-999';
      final redactor = SecretRedactor();
      final client = _MockHttpClient((req, body) async {
        return _jsonResponse(
          <String, dynamic>{'error': 'Invalid key $secret'},
          statusCode: 401,
        );
      });

      final driver = OpenAiDriver(
        apiKey: secret,
        redactor: redactor,
        httpClient: client,
      );
      final req = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'gpt-4o',
        ),
        prompt: _simplePrompt(),
      );

      await expectLater(
        driver.chatStream(req).toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'AUTH_FAILED')
              .having((e) => e.error.message, 'message', isNot(contains(secret))),
        ),
      );
    });

    test('injects prompt_cache_key for non-empty sessionUuid across normal and reasoning models, and omits when blank [D-605]', () {
      final driver = OpenAiDriver(apiKey: 'sk-test');
      addTearDown(driver.close);

      // Normal model with non-empty sessionUuid
      final normalBody = driver.buildRequestBody(
        LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'openai-session-uuid-1',
          model: const ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-4o-mini',
          ),
          prompt: _simplePrompt(),
          temperature: 0.4,
          maxTokens: 300,
        ),
      );
      expect(normalBody['prompt_cache_key'], equals('openai-session-uuid-1'));
      expect(normalBody['temperature'], equals(0.4));
      expect(normalBody['max_output_tokens'], equals(300));
      expect(normalBody.containsKey('max_tokens'), isFalse);
      expect(normalBody.containsKey('include'), isFalse);

      // Reasoning model with non-empty sessionUuid
      final reasoningBody = driver.buildRequestBody(
        LlmChatRequest(
          sessionId: 's1',
          sessionUuid: 'openai-session-uuid-2',
          model: const ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-6.1-terra',
          ),
          prompt: _simplePrompt(),
          temperature: 0.7,
          maxTokens: 1024,
        ),
      );
      expect(reasoningBody['prompt_cache_key'], equals('openai-session-uuid-2'));
      expect(reasoningBody.containsKey('temperature'), isFalse);
      expect(reasoningBody.containsKey('max_tokens'), isFalse);
      expect(reasoningBody['max_output_tokens'], equals(1024));
      expect(
        reasoningBody['include'],
        equals(const <String>['reasoning.encrypted_content']),
      );

      // Empty and whitespace-only sessionUuid must omit prompt_cache_key
      for (final blankUuid in const <String>['', '   ']) {
        final blankNormal = driver.buildRequestBody(
          LlmChatRequest(
            sessionId: 's1',
            sessionUuid: blankUuid,
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-4o-mini',
            ),
            prompt: _simplePrompt(),
          ),
        );
        expect(blankNormal.containsKey('prompt_cache_key'), isFalse);

        final blankReasoning = driver.buildRequestBody(
          LlmChatRequest(
            sessionId: 's1',
            sessionUuid: blankUuid,
            model: const ModelIdentifier(
              provider: LlmProviderId.openai,
              modelName: 'gpt-5-mini',
            ),
            prompt: _simplePrompt(),
            maxTokens: 512,
          ),
        );
        expect(blankReasoning.containsKey('prompt_cache_key'), isFalse);
        expect(blankReasoning['max_output_tokens'], equals(512));
      }
    });
  });

  group('GeminiDriver [D-402], [D-404]', () {
    test('uses x-goog-api-key header without ?key=, strips unsupported schema keys, coalesces tool turns, and extracts cachedContentTokenCount', () async {
      final client = _MockHttpClient((req, body) async {
        return _sseResponse(<String>[
          'data: ${jsonEncode(<String, dynamic>{
                'candidates': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'content': <String, dynamic>{
                      'role': 'model',
                      'parts': <Map<String, dynamic>>[
                        <String, dynamic>{'thought': true, 'text': 'Planning...'},
                        <String, dynamic>{
                          'functionCall': <String, dynamic>{
                            'name': 'fs_read',
                            'args': <String, dynamic>{'path': 'pubspec.yaml'},
                          },
                          'thoughtSignature': 'sig_xyz_123',
                        },
                      ],
                    },
                    'finishReason': 'STOP',
                  },
                ],
                'usageMetadata': <String, dynamic>{
                  'promptTokenCount': 100,
                  'candidatesTokenCount': 15,
                  'totalTokenCount': 115,
                  'cachedContentTokenCount': 64,
                },
              })}',
        ]);
      });

      final envDir = createTempTestDir('gemini_env_');
      final agentOsDir = Directory('${envDir.path}${Platform.pathSeparator}.agent_os')
        ..createSync(recursive: true);
      File('${agentOsDir.path}${Platform.pathSeparator}.env')
          .writeAsStringSync('GOOGLE_API_KEY=goog-fallback-secret-777\n');
      final envLoader = LlmEnvLoader(
        sessionCwd: envDir.path,
        currentDirectoryPath: envDir.path,
        processEnvironment: const <String, String>{},
      );

      final driver = GeminiDriver(envLoader: envLoader, httpClient: client);
      final prompt = _simplePrompt(
        tools: <SyscallToolSchema>[
          SyscallToolSchema(
            name: 'fs_read',
            description: 'Read a file',
            parametersJsonSchema: <String, dynamic>{
              r'$schema': 'http://json-schema.org/draft-07/schema#',
              'type': 'object',
              'additionalProperties': false,
              'properties': <String, dynamic>{
                'path': <String, dynamic>{'type': 'string'},
              },
              'required': <String>['path'],
            },
          ),
        ],
        extraMessages: <ProjectedMessage>[
          ProjectedMessage(
            role: ProjectedRole.assistant,
            content: '',
            segmentIndex: 2,
            toolCalls: <ProjectedToolCall>[
              ProjectedToolCall(
                id: 'c1',
                name: 'tool_a',
                arguments: const <String, dynamic>{'x': 1},
              ),
              ProjectedToolCall(
                id: 'c2',
                name: 'tool_b',
                arguments: const <String, dynamic>{'y': 2},
              ),
            ],
          ),
          ProjectedMessage(
            role: ProjectedRole.tool,
            content: '{"ok":true}',
            segmentIndex: 2,
            toolCallId: 'c1',
            toolName: 'tool_a',
          ),
          ProjectedMessage(
            role: ProjectedRole.tool,
            content: 'plain text output',
            segmentIndex: 2,
            toolCallId: 'c2',
            toolName: 'tool_b',
          ),
        ],
      );

      final req = LlmChatRequest(
        sessionId: 's_gem',
        sessionUuid: 'u_gem',
        model: const ModelIdentifier(
          provider: LlmProviderId.gemini,
          modelName: 'gemini-2.5-flash',
        ),
        prompt: prompt,
        temperature: 0.2,
        maxTokens: 512,
      );

      final events = await driver.chatStream(req).toList();
      expect(events.whereType<LlmThoughtDelta>().single.text, equals('Planning...'));
      expect(events.whereType<LlmToolCallEvent>().single.toolCall.name, equals('fs_read'));
      final done = events.whereType<LlmDoneEvent>().single.response;
      expect(done.usage.cachedTokens, equals(64));
      expect(done.rawReasoningDetails, isA<List<dynamic>>());

      final sent = client.requests.single;
      expect(
        sent.uri.toString(),
        equals(
          'https://generativelanguage.googleapis.com/v1beta/models/gemini-2.5-flash:streamGenerateContent?alt=sse',
        ),
      );
      expect(sent.uri.queryParameters.containsKey('key'), isFalse);
      expect(sent.headers['x-goog-api-key'], equals('goog-fallback-secret-777'));

      // Verify $schema and additionalProperties stripped.
      final tools = sent.jsonBody['tools'] as List;
      final decl = (tools.first as Map)['functionDeclarations'].first as Map;
      final params = decl['parameters'] as Map;
      expect(params.containsKey(r'$schema'), isFalse);
      expect(params.containsKey('additionalProperties'), isFalse);

      // Verify consecutive tool messages coalesced into a single user turn.
      final contents = sent.jsonBody['contents'] as List;
      final lastTurn = contents.last as Map;
      expect(lastTurn['role'], equals('user'));
      final toolParts = lastTurn['parts'] as List;
      expect(toolParts, hasLength(2));
      expect(toolParts[0]['functionResponse']['name'], equals('tool_a'));
      expect(toolParts[0]['functionResponse']['response'], equals(<String, dynamic>{'ok': true}));
      expect(toolParts[1]['functionResponse']['name'], equals('tool_b'));
      expect(
        toolParts[1]['functionResponse']['response'],
        equals(<String, dynamic>{'result': 'plain text output'}),
      );
    });

    test('preserves thoughtSignature on same-model turns and drops it when CanonicalIrProjector switches model', () async {
      final memory = VirtualContextMemory(
        sessionId: 's1',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'System',
          tools: const <SyscallToolSchema>[],
        ),
      );
      memory.historySegment.append(const CanonicalUserTurn(text: 'Read file'));
      memory.historySegment.append(
        CanonicalAssistantTurn(
          originProvider: LlmProviderId.gemini.id,
          originModel: 'gemini-2.5-pro',
          content: '',
          toolCalls: <CanonicalToolCall>[
            CanonicalToolCall(
              canonicalCallId: 'gemini_call_1',
              name: 'fs_read',
              arguments: const <String, dynamic>{'path': 'a.txt'},
            ),
          ],
          rawReasoningDetails: <Map<String, dynamic>>[
            <String, dynamic>{'thought': true, 'text': 'secret thought'},
            <String, dynamic>{
              'functionCall': <String, dynamic>{
                'name': 'fs_read',
                'args': <String, dynamic>{'path': 'a.txt'},
              },
              'thoughtSignature': 'sig_keep_or_drop',
            },
          ],
        ),
      );

      const projector = CanonicalIrProjector();
      final client = _MockHttpClient((req, body) async {
        return _sseResponse(<String>[
          'data: ${jsonEncode(<String, dynamic>{
                'candidates': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'content': <String, dynamic>{
                      'parts': <Map<String, dynamic>>[
                        <String, dynamic>{'text': 'Done'},
                      ],
                    },
                    'finishReason': 'STOP',
                  },
                ],
              })}',
        ]);
      });

      final geminiDriver = GeminiDriver(apiKey: 'gem-key', httpClient: client);

      // 1) Same model (gemini / gemini-2.5-pro) -> echoes thoughtSignature.
      final sameModelPrompt = projector.project(
        memory,
        targetProvider: LlmProviderId.gemini.id,
        targetModel: 'gemini-2.5-pro',
      );
      await _collectDone(
        geminiDriver.chatStream(
          LlmChatRequest(
            sessionId: 's1',
            sessionUuid: 'u1',
            model: const ModelIdentifier(
              provider: LlmProviderId.gemini,
              modelName: 'gemini-2.5-pro',
            ),
            prompt: sameModelPrompt,
          ),
        ),
      );
      final sameModelBody = client.requests.last.jsonBody;
      final sameModelParts =
          ((sameModelBody['contents'] as List)[1] as Map)['parts'] as List;
      expect(sameModelParts[1]['thoughtSignature'], equals('sig_keep_or_drop'));

      // 2) Different Gemini model (gemini-2.5-flash) -> CanonicalIrProjector clears rawReasoningDetails.
      final diffModelPrompt = projector.project(
        memory,
        targetProvider: LlmProviderId.gemini.id,
        targetModel: 'gemini-2.5-flash',
      );
      await _collectDone(
        geminiDriver.chatStream(
          LlmChatRequest(
            sessionId: 's1',
            sessionUuid: 'u1',
            model: const ModelIdentifier(
              provider: LlmProviderId.gemini,
              modelName: 'gemini-2.5-flash',
            ),
            prompt: diffModelPrompt,
          ),
        ),
      );
      final diffModelBody = client.requests.last.jsonBody;
      final diffModelParts =
          ((diffModelBody['contents'] as List)[1] as Map)['parts'] as List;
      expect(
        diffModelParts.any((p) => (p as Map).containsKey('thoughtSignature')),
        isFalse,
      );
      expect(diffModelParts.first['functionCall']['name'], equals('fs_read'));
    });

    test('redacts GEMINI_API_KEY on 500 provider errors', () async {
      const secret = 'AIzaSySecretKeyForTest12345';
      final client = _MockHttpClient((req, body) async {
        return _jsonResponse(
          <String, dynamic>{'error': 'Server error for $secret'},
          statusCode: 500,
        );
      });

      final driver = GeminiDriver(apiKey: secret, httpClient: client);
      final req = LlmChatRequest(
        sessionId: 's1',
        sessionUuid: 'u1',
        model: const ModelIdentifier(
          provider: LlmProviderId.gemini,
          modelName: 'gemini-2.5-flash',
        ),
        prompt: _simplePrompt(),
      );

      await expectLater(
        driver.chatStream(req).toList(),
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.eprovider)
              .having((e) => e.error.reason, 'reason', 'PROVIDER_ERROR')
              .having((e) => e.error.message, 'message', isNot(contains(secret))),
        ),
      );
    });
  });

  group('NousPortalDriver [D-402], [D-403]', () {
    test('completes on SSE EOF without [DONE], extracts usage.cost and reasoning_content, and echoes back on same model', () async {
      final client = _MockHttpClient((req, body) async {
        return _sseResponse(<String>[
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'delta': <String, dynamic>{
                      'reasoning_content': 'Step 1. ',
                      'reasoning_details': <Map<String, dynamic>>[
                        <String, dynamic>{'type': 'reasoning', 'text': 'Step 1. '},
                      ],
                    },
                  },
                ],
              })}',
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'delta': <String, dynamic>{'content': 'Final answer'},
                    'finish_reason': 'stop',
                  },
                ],
                'usage': <String, dynamic>{
                  'prompt_tokens': 10,
                  'completion_tokens': 5,
                  'total_tokens': 15,
                  'cost': 0.00125,
                },
              })}',
          // Intentionally omit `data: [DONE]` to verify EOF completion.
        ]);
      });

      final driver = NousPortalDriver(
        apiKey: 'nous-secret-key',
        httpClient: client,
      );
      final req = LlmChatRequest(
        sessionId: 's_nous',
        sessionUuid: 'u_nous',
        model: const ModelIdentifier(
          provider: LlmProviderId.nousPortal,
          modelName: 'Hermes-4-70B',
        ),
        prompt: _simplePrompt(),
      );

      final done = await _collectDone(driver.chatStream(req));
      expect(done.content, equals('Final answer'));
      expect(done.thoughtText, equals('Step 1. '));
      expect(done.usage.costMicroUsd, equals(1250));
      expect(done.rawReasoningDetails, isA<Map<dynamic, dynamic>>());

      final firstSent = client.requests.single;
      expect(
        firstSent.uri.toString(),
        equals('https://inference-api.nousresearch.com/v1/chat/completions'),
      );
      expect(firstSent.headers['Authorization'], equals('Bearer nous-secret-key'));

      // Verify same-model echo-back via CanonicalIrProjector.
      final memory = VirtualContextMemory(
        sessionId: 's_nous',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'System',
          tools: const <SyscallToolSchema>[],
        ),
      );
      memory.historySegment.append(
        CanonicalAssistantTurn(
          originProvider: LlmProviderId.nousPortal.id,
          originModel: 'Hermes-4-70B',
          content: done.content,
          rawReasoningDetails: done.rawReasoningDetails,
        ),
      );

      final projectedSame = const CanonicalIrProjector().project(
        memory,
        targetProvider: LlmProviderId.nousPortal.id,
        targetModel: 'Hermes-4-70B',
      );
      await _collectDone(
        driver.chatStream(
          LlmChatRequest(
            sessionId: 's_nous',
            sessionUuid: 'u_nous',
            model: const ModelIdentifier(
              provider: LlmProviderId.nousPortal,
              modelName: 'Hermes-4-70B',
            ),
            prompt: projectedSame,
          ),
        ),
      );
      final echoMsgs = client.requests.last.jsonBody['messages'] as List;
      expect(echoMsgs.last['reasoning_content'], equals('Step 1. '));
      expect(echoMsgs.last['reasoning_details'], isA<List<dynamic>>());
    });

    test('injects x-session-id, session_id, and top-level cache_control per GatewayExplicitCachePolicy [D-603]', () async {
      final client = _MockHttpClient((req, body) async {
        return _sseResponse(<String>[
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'delta': <String, dynamic>{
                      'reasoning_content': 'Part1 ',
                      'reasoning_details': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'index': 0,
                          'type': 'reasoning.summary',
                          'summary': 'Sum1 ',
                        },
                      ],
                    },
                  },
                ],
              })}',
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'delta': <String, dynamic>{
                      'reasoning_content': 'Part2',
                      'reasoning_details': <Map<String, dynamic>>[
                        <String, dynamic>{
                          'index': 0,
                          'type': 'reasoning.summary',
                          'summary': 'Sum2',
                        },
                      ],
                      'content': 'OK',
                    },
                    'finish_reason': 'stop',
                  },
                ],
              })}',
        ]);
      });

      final driver = NousPortalDriver(
        apiKey: 'nous-secret-key',
        httpClient: client,
      );

      // 1) anthropic/claude-haiku-4.5 -> x-session-id + session_id + top-level cache_control
      final anthropicDone = await _collectDone(
        driver.chatStream(
          LlmChatRequest(
            sessionId: 's_nous',
            sessionUuid: 'nous-sticky-uuid-1',
            model: const ModelIdentifier(
              provider: LlmProviderId.nousPortal,
              modelName: 'anthropic/claude-haiku-4.5',
            ),
            prompt: _simplePrompt(),
          ),
        ),
      );
      final anthropicReq = client.requests.last;
      expect(anthropicReq.headers['x-session-id'], equals('nous-sticky-uuid-1'));
      expect(anthropicReq.jsonBody['session_id'], equals('nous-sticky-uuid-1'));
      expect(
        anthropicReq.jsonBody['cache_control'],
        equals(<String, dynamic>{'type': 'ephemeral'}),
      );
      for (final m in anthropicReq.jsonBody['messages'] as List<dynamic>) {
        expect((m as Map<String, dynamic>)['content'], isA<String>());
      }
      // Verify normalized reasoning_details alongside reasoning_content ([D-604] compat)
      final rawMap = anthropicDone.rawReasoningDetails as Map<String, dynamic>;
      expect(rawMap['reasoning_content'], equals('Part1 Part2'));
      expect(
        rawMap['reasoning_details'],
        equals(<Map<String, dynamic>>[
          <String, dynamic>{
            'index': 0,
            'type': 'reasoning.summary',
            'summary': 'Sum1 Sum2',
          },
        ]),
      );

      // 2) qwen/qwen3-coder-flash -> top-level cache_control
      final qwenReq = LlmChatRequest(
        sessionId: 's_nous',
        sessionUuid: 'nous-sticky-uuid-2',
        model: const ModelIdentifier(
          provider: LlmProviderId.nousPortal,
          modelName: 'qwen/qwen3-coder-flash',
        ),
        prompt: _simplePrompt(),
      );
      final qwenBody = driver.buildRequestBody(qwenReq);
      expect(qwenBody['session_id'], equals('nous-sticky-uuid-2'));
      expect(
        qwenBody['cache_control'],
        equals(<String, dynamic>{'type': 'ephemeral'}),
      );

      // 3) deepseek/deepseek-v3.2 -> NO cache_control, keeps Sticky Session
      final deepseekReq = LlmChatRequest(
        sessionId: 's_nous',
        sessionUuid: 'nous-sticky-uuid-3',
        model: const ModelIdentifier(
          provider: LlmProviderId.nousPortal,
          modelName: 'deepseek/deepseek-v3.2',
        ),
        prompt: _simplePrompt(),
      );
      final deepseekHeaders = driver.buildHeaders(deepseekReq, apiKey: 'k');
      final deepseekBody = driver.buildRequestBody(deepseekReq);
      expect(deepseekHeaders['x-session-id'], equals('nous-sticky-uuid-3'));
      expect(deepseekBody['session_id'], equals('nous-sticky-uuid-3'));
      expect(deepseekBody.containsKey('cache_control'), isFalse);

      // 4) Empty / whitespace sessionUuid omits x-session-id and session_id
      for (final blankUuid in const <String>['', '   ']) {
        final blankReq = LlmChatRequest(
          sessionId: 's_nous',
          sessionUuid: blankUuid,
          model: const ModelIdentifier(
            provider: LlmProviderId.nousPortal,
            modelName: 'anthropic/claude-haiku-4.5',
          ),
          prompt: _simplePrompt(),
        );
        final blankHeaders = driver.buildHeaders(blankReq, apiKey: 'k');
        final blankBody = driver.buildRequestBody(blankReq);
        expect(blankHeaders.containsKey('x-session-id'), isFalse);
        expect(blankBody.containsKey('session_id'), isFalse);
        expect(
          blankBody['cache_control'],
          equals(<String, dynamic>{'type': 'ephemeral'}),
        );
      }
    });
  });

  group('LocalOpenAiCompatDriver [D-402], [D-403]', () {
    test('normalizes /v1 URLs without /v1/v1 duplication and throws EINVAL when unset', () {
      expect(
        LocalOpenAiCompatDriver.normalizeChatEndpoint('http://127.0.0.1:8080')
            .toString(),
        equals('http://127.0.0.1:8080/v1/chat/completions'),
      );
      expect(
        LocalOpenAiCompatDriver.normalizeChatEndpoint('http://127.0.0.1:8080/v1')
            .toString(),
        equals('http://127.0.0.1:8080/v1/chat/completions'),
      );
      expect(
        LocalOpenAiCompatDriver.normalizeChatEndpoint('http://127.0.0.1:8080/v1/')
            .toString(),
        equals('http://127.0.0.1:8080/v1/chat/completions'),
      );
      expect(
        LocalOpenAiCompatDriver.normalizeChatEndpoint(
          'http://127.0.0.1:8080/v1/chat/completions',
        ).toString(),
        equals('http://127.0.0.1:8080/v1/chat/completions'),
      );

      final emptyDir = createTempTestDir('compat_empty_');
      final envLoader = LlmEnvLoader(
        sessionCwd: emptyDir.path,
        currentDirectoryPath: emptyDir.path,
        processEnvironment: const <String, String>{},
      );
      final unsetDriver = LocalOpenAiCompatDriver(envLoader: envLoader);
      expect(
        unsetDriver.resolveEndpoint,
        throwsA(
          isA<LlmDriverException>()
              .having((e) => e.error.code, 'code', SyscallErrorCode.einval)
              .having((e) => e.error.reason, 'reason', 'MISSING_BASE_URL'),
        ),
      );
    });

    test('connects without Authorization header when API key is unset and extracts timings.cache_n', () async {
      final client = _MockHttpClient((req, body) async {
        return _sseResponse(<String>[
          'data: ${jsonEncode(<String, dynamic>{
                'choices': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'delta': <String, dynamic>{'content': 'Local OK'},
                    'finish_reason': 'stop',
                  },
                ],
                'usage': <String, dynamic>{
                  'prompt_tokens': 50,
                  'completion_tokens': 2,
                  'total_tokens': 52,
                },
                'timings': <String, dynamic>{'cache_n': 42},
              })}',
          'data: [DONE]',
        ]);
      });

      final emptyDir = createTempTestDir('compat_noauth_');
      final envLoader = LlmEnvLoader(
        sessionCwd: emptyDir.path,
        currentDirectoryPath: emptyDir.path,
        processEnvironment: const <String, String>{},
      );
      final driver = LocalOpenAiCompatDriver(
        baseUrl: 'http://127.0.0.1:11838/v1',
        envLoader: envLoader,
        httpClient: client,
      );

      final done = await _collectDone(
        driver.chatStream(
          LlmChatRequest(
            sessionId: 's_local',
            sessionUuid: 'u_local',
            model: const ModelIdentifier(
              provider: LlmProviderId.openaiCompat,
              modelName: 'meta-llama/llama-3.3-70b',
            ),
            prompt: _simplePrompt(),
          ),
        ),
      );

      expect(done.content, equals('Local OK'));
      expect(done.usage.cachedTokens, equals(42));
      expect(client.requests.single.headers.containsKey('Authorization'), isFalse);
      expect(
        client.requests.single.uri.toString(),
        equals('http://127.0.0.1:11838/v1/chat/completions'),
      );
    });
  });

  group('LlmRouter.withDefaults [D-402]', () {
    test('registers all 7 providers and forwards baseUrl overrides', () {
      final router = LlmRouter.withDefaults(
        openAiBaseUrl: 'http://127.0.0.1:9001/v1',
        geminiBaseUrl: 'http://127.0.0.1:9002',
        nousPortalBaseUrl: 'http://127.0.0.1:9003/v1',
        openAiCompatBaseUrl: 'http://127.0.0.1:9004/v1',
      );

      for (final id in LlmProviderId.values) {
        expect(router.driverFor(id), isNotNull, reason: 'Missing driver for ${id.id}');
      }
      expect(router.driverFor(LlmProviderId.openai), isA<OpenAiDriver>());
      expect(router.driverFor(LlmProviderId.gemini), isA<GeminiDriver>());
      expect(router.driverFor(LlmProviderId.nousPortal), isA<NousPortalDriver>());
      expect(router.driverFor(LlmProviderId.openaiCompat), isA<LocalOpenAiCompatDriver>());
    });
  });

  group('ContextWindowResolver new 4 providers [D-405]', () {
    test('resolves Gemini /v1beta/models with x-goog-api-key, caches on success, and does not negative-cache on failure', () async {
      var shouldFail = true;
      var callCount = 0;
      final client = _MockHttpClient((req, body) async {
        callCount++;
        if (shouldFail) {
          return _jsonResponse(<String, dynamic>{'error': 'down'}, statusCode: 503);
        }
        return _jsonResponse(<String, dynamic>{
          'models': <Map<String, dynamic>>[
            <String, dynamic>{
              'name': 'models/gemini-2.5-flash',
              'inputTokenLimit': 1048576,
              'outputTokenLimit': 65536,
            },
          ],
        });
      });

      final resolver = ContextWindowResolver(
        geminiBaseUrl: 'https://generativelanguage.googleapis.com',
        httpClient: client,
        processEnvironment: const <String, String>{
          'GEMINI_API_KEY': 'gem-ctx-secret',
        },
      );

      const model = ModelIdentifier(
        provider: LlmProviderId.gemini,
        modelName: 'gemini-2.5-flash',
      );

      // 1) Failure returns conservative fallback 131072 without negative caching.
      final fallbackSpec = await resolver.resolve(model);
      expect(fallbackSpec.contextWindowTokens, equals(131072));
      expect(fallbackSpec.isLoadedExact, isFalse);
      expect(fallbackSpec.source, equals('fallback:gemini'));

      // 2) Recovery probes again and caches exact inputTokenLimit.
      shouldFail = false;
      final exactSpec = await resolver.resolve(model);
      expect(exactSpec.contextWindowTokens, equals(1048576));
      expect(exactSpec.maxCompletionTokens, equals(65536));
      expect(exactSpec.isLoadedExact, isTrue);
      expect(exactSpec.source, equals('gemini:/v1beta/models'));

      // 3) Subsequent resolve uses cache without new HTTP call.
      await resolver.resolve(model);
      expect(callCount, equals(2));
      expect(client.requests.first.uri.queryParameters.containsKey('key'), isFalse);
      expect(client.requests.first.headers['x-goog-api-key'], equals('gem-ctx-secret'));
    });

    test('resolves Nous Portal /v1/models and falls back to 131072 on failure', () async {
      final client = _MockHttpClient((req, body) async {
        return _jsonResponse(<String, dynamic>{
          'data': <Map<String, dynamic>>[
            <String, dynamic>{
              'id': 'Hermes-4-70B',
              'context_length': 131072,
              'top_provider': <String, dynamic>{
                'context_length': 262144,
                'max_completion_tokens': 16384,
              },
            },
          ],
        });
      });

      final resolver = ContextWindowResolver(
        nousPortalBaseUrl: 'https://inference-api.nousresearch.com/v1',
        httpClient: client,
        processEnvironment: const <String, String>{
          'NOUS_API_KEY': 'nous-ctx-key',
        },
      );

      final spec = await resolver.resolve(
        const ModelIdentifier(
          provider: LlmProviderId.nousPortal,
          modelName: 'Hermes-4-70B',
        ),
      );
      expect(spec.contextWindowTokens, equals(262144));
      expect(spec.maxCompletionTokens, equals(16384));
      expect(spec.isLoadedExact, isTrue);
      expect(spec.source, equals('nous-portal:/models'));
    });

    test('resolves openai-compat in priority order: /props n_ctx > /v1/models meta.n_ctx_train > 32768 fallback', () async {
      var propsStatus = 200;
      var modelsStatus = 200;
      final client = _MockHttpClient((req, body) async {
        if (req.url.path == '/props') {
          if (propsStatus != 200) {
            return _jsonResponse(<String, dynamic>{}, statusCode: propsStatus);
          }
          return _jsonResponse(<String, dynamic>{
            'default_generation_settings': <String, dynamic>{'n_ctx': 65536},
          });
        }
        if (req.url.path == '/v1/models') {
          if (modelsStatus != 200) {
            return _jsonResponse(<String, dynamic>{}, statusCode: modelsStatus);
          }
          return _jsonResponse(<String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'local-qwen',
                'meta': <String, dynamic>{'n_ctx_train': 131072},
              },
            ],
          });
        }
        return _jsonResponse(<String, dynamic>{}, statusCode: 404);
      });

      const model = ModelIdentifier(
        provider: LlmProviderId.openaiCompat,
        modelName: 'local-qwen',
      );

      // Priority 1: /props
      final resolverProps = ContextWindowResolver(
        openAiCompatBaseUrl: 'http://127.0.0.1:8080/v1',
        httpClient: client,
        processEnvironment: const <String, String>{},
      );
      final propsSpec = await resolverProps.resolve(model);
      expect(propsSpec.contextWindowTokens, equals(65536));
      expect(propsSpec.isLoadedExact, isTrue);
      expect(propsSpec.source, equals('openai-compat:/props'));

      // Priority 2: /v1/models meta.n_ctx_train when /props fails
      propsStatus = 404;
      final resolverModels = ContextWindowResolver(
        openAiCompatBaseUrl: 'http://127.0.0.1:8080/v1',
        httpClient: client,
        processEnvironment: const <String, String>{},
      );
      final modelsSpec = await resolverModels.resolve(model);
      expect(modelsSpec.contextWindowTokens, equals(131072));
      expect(modelsSpec.isLoadedExact, isFalse);
      expect(modelsSpec.source, equals('openai-compat:/v1/models'));

      // Priority 3: 32768 fallback when both fail
      modelsStatus = 500;
      final resolverFallback = ContextWindowResolver(
        openAiCompatBaseUrl: 'http://127.0.0.1:8080/v1',
        httpClient: client,
        processEnvironment: const <String, String>{},
      );
      final fallbackSpec = await resolverFallback.resolve(model);
      expect(fallbackSpec.contextWindowTokens, equals(32768));
      expect(fallbackSpec.isLoadedExact, isFalse);
      expect(fallbackSpec.source, equals('fallback:openai-compat'));
    });

    test('resolves openai-compat against Strata meta.n_ctx and Ollama /api/ps -> /api/show', () async {
      var psModels = <Map<String, dynamic>>[];
      final ollamaClient = _MockHttpClient((req, body) async {
        if (req.url.path == '/props') {
          return _jsonResponse(<String, dynamic>{}, statusCode: 404);
        }
        if (req.url.path == '/v1/models') {
          return _jsonResponse(<String, dynamic>{
            'object': 'list',
            'data': <Map<String, dynamic>>[
              <String, dynamic>{'id': 'muse-glimmer-1.5:30b', 'object': 'model'},
            ],
          });
        }
        if (req.url.path == '/api/ps') {
          return _jsonResponse(<String, dynamic>{'models': psModels});
        }
        if (req.url.path == '/api/show') {
          return _jsonResponse(<String, dynamic>{
            'model_info': <String, dynamic>{
              'muse-glimmer.context_length': 1048576,
            },
            'parameters': 'temperature 1\nnum_ctx 65536\n',
          });
        }
        return _jsonResponse(<String, dynamic>{}, statusCode: 404);
      });

      const ollamaModel = ModelIdentifier(
        provider: LlmProviderId.openaiCompat,
        modelName: 'muse-glimmer-1.5:30b',
      );
      final resolver = ContextWindowResolver(
        openAiCompatBaseUrl: 'http://192.168.0.5:11434/v1',
        httpClient: ollamaClient,
        processEnvironment: const <String, String>{},
      );

      // Unloaded -> falls through to /api/show num_ctx
      final unloaded = await resolver.resolve(ollamaModel);
      expect(unloaded.contextWindowTokens, equals(65536));
      expect(unloaded.isLoadedExact, isFalse);
      expect(unloaded.source, equals('openai-compat:/api/show:num_ctx'));

      // Loaded -> forceRefreshPs picks up exact VRAM context_length from /api/ps
      psModels = <Map<String, dynamic>>[
        <String, dynamic>{
          'name': 'muse-glimmer-1.5:30b',
          'context_length': 131072,
        },
      ];
      final loaded = await resolver.resolve(ollamaModel, forceRefreshPs: true);
      expect(loaded.contextWindowTokens, equals(131072));
      expect(loaded.isLoadedExact, isTrue);
      expect(loaded.source, equals('openai-compat:/api/ps'));

      // Strata /v1/models with meta.n_ctx when /props is unavailable
      final strataClient = _MockHttpClient((req, body) async {
        if (req.url.path == '/v1/models') {
          return _jsonResponse(<String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'qwen3.8-flash-next-iq3_xxs',
                'meta': <String, dynamic>{'n_ctx': 131072},
              },
            ],
          });
        }
        return _jsonResponse(<String, dynamic>{}, statusCode: 404);
      });
      final strataResolver = ContextWindowResolver(
        openAiCompatBaseUrl: 'http://192.168.0.5:11838/v1',
        httpClient: strataClient,
        processEnvironment: const <String, String>{},
      );
      final strataSpec = await strataResolver.resolve(
        const ModelIdentifier(
          provider: LlmProviderId.openaiCompat,
          modelName: 'qwen3.8-flash-next-iq3_xxs',
        ),
      );
      expect(strataSpec.contextWindowTokens, equals(131072));
      expect(strataSpec.source, equals('openai-compat:/v1/models'));
    });

    test('resolves OpenAI known model families and falls back to 128000', () async {
      final resolver = ContextWindowResolver(
        processEnvironment: const <String, String>{},
      );
      final o3Spec = await resolver.resolve(
        const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'o3-mini',
        ),
      );
      expect(o3Spec.contextWindowTokens, equals(200000));
      expect(o3Spec.source, equals('openai:static'));

      final unknownSpec = await resolver.resolve(
        const ModelIdentifier(
          provider: LlmProviderId.openai,
          modelName: 'custom-openai-model',
        ),
      );
      expect(unknownSpec.contextWindowTokens, equals(128000));
      expect(unknownSpec.source, equals('fallback:openai'));
    });
  });
}
