import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

LlmChatRequest _buildRequest({
  String modelName = 'deepseek-v4-pro',
  String sessionUuid = 'ses_test_opencode_go_01',
  ReasoningEffort? reasoningEffort,
  List<ProjectedMessage>? messages,
}) {
  return LlmChatRequest(
    sessionId: 'session-1',
    sessionUuid: sessionUuid,
    model: ModelIdentifier(
      provider: LlmProviderId.opencodeGo,
      modelName: modelName,
    ),
    reasoningEffort: reasoningEffort,
    prompt: ProjectedPrompt(
      messages: messages ??
          <ProjectedMessage>[
            ProjectedMessage(
              role: ProjectedRole.system,
              content: 'You are a helpful coding assistant.',
            ),
            ProjectedMessage(
              role: ProjectedRole.user,
              content: 'Hello OpenCode Go',
            ),
          ],
      tools: const <SyscallToolSchema>[],
    ),
  );
}

void main() {
  group('OpenCode Go ProviderEndpointRegistry & ModelIdentifier', () {
    test('ModelIdentifier parses opencode-go/<model>', () {
      final parsed = ModelIdentifier.parse('opencode-go/deepseek-v4-pro');
      expect(parsed.ok, isTrue);
      expect(parsed.value!.provider, LlmProviderId.opencodeGo);
      expect(parsed.value!.modelName, 'deepseek-v4-pro');
      expect(parsed.value!.canonicalId, 'opencode-go/deepseek-v4-pro');
    });

    test('normalizes OpenCode Go chat and models URIs across URL variants', () {
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoChatUri('').toString(),
        'https://opencode.ai/inference/go/openai/v1/chat/completions',
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoChatUri(
          'https://opencode.ai/inference/go/openai/v1',
        ).toString(),
        'https://opencode.ai/inference/go/openai/v1/chat/completions',
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoChatUri(
          'https://opencode.ai/inference/go',
        ).toString(),
        'https://opencode.ai/inference/go/openai/v1/chat/completions',
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoChatUri(
          'https://opencode.ai/zen/go/v1',
        ).toString(),
        'https://opencode.ai/zen/go/v1/chat/completions',
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoChatUri(
          'https://opencode.ai/inference/go/openai/v1/chat/completions',
        ).toString(),
        'https://opencode.ai/inference/go/openai/v1/chat/completions',
      );

      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoModelsUri(
          'https://opencode.ai/inference/go/openai/v1',
        ).toString(),
        'https://opencode.ai/inference/go/v1/models',
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoModelsUri(
          'https://opencode.ai/inference/go/openai/v1/chat/completions',
        ).toString(),
        'https://opencode.ai/inference/go/v1/models',
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoModelsUri(
          'https://opencode.ai/inference/go',
        ).toString(),
        'https://opencode.ai/inference/go/v1/models',
      );
      expect(
        ProviderEndpointRegistry.normalizeOpenCodeGoModelsUri(
          'https://opencode.ai/zen/go/v1',
        ).toString(),
        'https://opencode.ai/zen/go/v1/models',
      );
    });
  });

  group('OpenCodeGoDriver', () {
    test('returns EPROVIDER MISSING_API_KEY when OPENCODE_API_KEY is unset', () async {
      final emptyDir =
          Directory.systemTemp.createTempSync('opencode_go_env_empty_');
      addTearDown(() {
        if (emptyDir.existsSync()) {
          emptyDir.deleteSync(recursive: true);
        }
      });
      final envLoader = LlmEnvLoader(
        currentDirectoryPath: emptyDir.path,
        processEnvironment: const <String, String>{},
      );
      final driver = OpenCodeGoDriver(envLoader: envLoader);
      final keyRes = driver.resolveApiKey();
      expect(keyRes.ok, isFalse);
      expect(keyRes.error!.code, SyscallErrorCode.eprovider);
      expect(keyRes.error!.reason, 'MISSING_API_KEY');
    });

    test('supports OPENCODE_API_KEY and fallback OPENCODE_GO_API_KEY', () {
      final emptyDir =
          Directory.systemTemp.createTempSync('opencode_go_env_fallback_');
      addTearDown(() {
        if (emptyDir.existsSync()) {
          emptyDir.deleteSync(recursive: true);
        }
      });
      final primaryEnv = LlmEnvLoader(
        currentDirectoryPath: emptyDir.path,
        processEnvironment: const <String, String>{
          'OPENCODE_API_KEY': 'oc_sk_primary',
          'OPENCODE_GO_API_KEY': 'oc_sk_fallback',
        },
      );
      expect(
        OpenCodeGoDriver(envLoader: primaryEnv).resolveApiKey().value,
        'oc_sk_primary',
      );

      final fallbackEnv = LlmEnvLoader(
        currentDirectoryPath: emptyDir.path,
        processEnvironment: const <String, String>{
          'OPENCODE_GO_API_KEY': 'oc_sk_fallback',
        },
      );
      expect(
        OpenCodeGoDriver(envLoader: fallbackEnv).resolveApiKey().value,
        'oc_sk_fallback',
      );
    });

    test('streams SSE response, sends x-opencode-session, echoes reasoning_content, and handles reasoning_effort', () async {
      late Uri capturedUri;
      late Map<String, String> capturedHeaders;
      late Map<String, dynamic> capturedBody;

      final ssePayload = [
        'data: ${jsonEncode(<String, dynamic>{
          'choices': <Map<String, dynamic>>[
            <String, dynamic>{
              'delta': <String, dynamic>{'reasoning_content': 'step 1'},
            },
          ],
        })}\n\n',
        'data: ${jsonEncode(<String, dynamic>{
          'choices': <Map<String, dynamic>>[
            <String, dynamic>{
              'delta': <String, dynamic>{'content': 'Hello from Go!'},
              'finish_reason': 'stop',
            },
          ],
          'usage': <String, dynamic>{
            'prompt_tokens': 20,
            'completion_tokens': 5,
            'total_tokens': 25,
            'prompt_tokens_details': <String, dynamic>{'cached_tokens': 10},
          },
        })}\n\n',
        'data: [DONE]\n\n',
      ].join();

      final mockClient = MockClient.streaming((request, bodyStream) async {
        capturedUri = request.url;
        capturedHeaders = Map<String, String>.from(request.headers);
        final rawBody = await bodyStream.bytesToString();
        capturedBody = jsonDecode(rawBody) as Map<String, dynamic>;
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(ssePayload)),
          200,
          headers: const <String, String>{'content-type': 'text/event-stream'},
        );
      });

      final envLoader = LlmEnvLoader(
        processEnvironment: const <String, String>{
          'OPENCODE_API_KEY': 'oc_sk_test_12345',
        },
      );
      final driver = OpenCodeGoDriver(
        envLoader: envLoader,
        httpClient: mockClient,
      );

      final request = _buildRequest(
        reasoningEffort: ReasoningEffort.high,
        messages: <ProjectedMessage>[
          ProjectedMessage(
            role: ProjectedRole.system,
            content: 'sys',
          ),
          ProjectedMessage(
            role: ProjectedRole.user,
            content: 'q1',
          ),
          ProjectedMessage(
            role: ProjectedRole.assistant,
            content: 'a1',
            rawReasoningDetails: const <String, dynamic>{
              'reasoning_content': 'prior thought',
            },
          ),
          ProjectedMessage(
            role: ProjectedRole.user,
            content: 'q2',
          ),
        ],
      );

      final events = await driver.chatStream(request).toList();
      final done = events.whereType<LlmDoneEvent>().single;

      expect(
        capturedUri.toString(),
        'https://opencode.ai/inference/go/openai/v1/chat/completions',
      );
      expect(capturedHeaders['Authorization'], 'Bearer oc_sk_test_12345');
      expect(capturedHeaders['x-opencode-session'], 'ses_test_opencode_go_01');
      expect(capturedBody['model'], 'deepseek-v4-pro');
      expect(capturedBody['reasoning_effort'], 'high');
      expect(capturedBody.containsKey('session_id'), isFalse);
      expect(capturedBody.containsKey('cache_control'), isFalse);

      final sentMessages = capturedBody['messages'] as List<dynamic>;
      final assistantMsg = sentMessages[2] as Map<String, dynamic>;
      expect(assistantMsg['reasoning_content'], 'prior thought');

      expect(done.response.content, 'Hello from Go!');
      expect(done.response.thoughtText, 'step 1');
      expect(done.response.usage.promptTokens, 20);
      expect(done.response.usage.completionTokens, 5);
      expect(done.response.usage.cachedTokens, 10);
      expect(
        (done.response.rawReasoningDetails as Map<String, dynamic>)['reasoning_content'],
        'step 1',
      );
    });

    test('omits reasoning_effort when request.reasoningEffort is null', () {
      final driver = OpenCodeGoDriver(apiKey: 'oc_sk_test');
      final body = driver.buildRequestBody(_buildRequest(reasoningEffort: null));
      expect(body.containsKey('reasoning_effort'), isFalse);
    });
  });

  group('OpenCode Go ModelCatalogService, ContextWindowResolver, and DecisionRouter', () {
    test('ModelCatalogService and ContextWindowResolver fetch /v1/models and resolve context_length', () async {
      final requestedUris = <Uri>[];
      final mockClient = MockClient((request) async {
        requestedUris.add(request.url);
        return http.Response(
          jsonEncode(<String, dynamic>{
            'data': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'deepseek-v4-pro',
                'context_length': 262144,
              },
              <String, dynamic>{
                'id': 'kimi-k3',
                'top_provider': <String, dynamic>{
                  'context_length': 131072,
                  'max_completion_tokens': 16384,
                },
              },
            ],
          }),
          200,
          headers: const <String, String>{'content-type': 'application/json'},
        );
      });

      final envLoader = LlmEnvLoader(
        processEnvironment: const <String, String>{
          'OPENCODE_API_KEY': 'oc_sk_catalog',
        },
      );
      final policy = ModelPolicy(
        config: ModelsConfig(
          providers: <LlmProviderId, ProviderModelsConfig>{
            for (final id in LlmProviderId.values)
              if (id != LlmProviderId.opencodeGo)
                id: ProviderModelsConfig(
                  provider: id,
                  enable: false,
                ),
          },
        ),
        envLoader: envLoader,
      );
      expect(policy.isProviderEnabled(LlmProviderId.opencodeGo), isTrue);

      final catalog = ModelCatalogService(httpClient: mockClient);
      final options = await catalog.resolveOptions(policy);
      expect(
        options.map((e) => e.id),
        equals(<String>['opencode-go/deepseek-v4-pro', 'opencode-go/kimi-k3']),
      );
      expect(
        requestedUris.first.toString(),
        'https://opencode.ai/inference/go/v1/models',
      );

      final resolver = ContextWindowResolver(
        envLoader: envLoader,
        httpClient: mockClient,
      );
      final spec = await resolver.resolve(
        const ModelIdentifier(
          provider: LlmProviderId.opencodeGo,
          modelName: 'deepseek-v4-pro',
        ),
      );
      expect(spec.contextWindowTokens, 262144);
      expect(spec.isLoadedExact, isTrue);
      expect(spec.source, 'opencode-go:/models');

      final fallbackSpec = await resolver.resolve(
        const ModelIdentifier(
          provider: LlmProviderId.opencodeGo,
          modelName: 'unknown-go-model',
        ),
      );
      expect(fallbackSpec.contextWindowTokens, 131072);
      expect(fallbackSpec.isLoadedExact, isFalse);
      expect(fallbackSpec.source, 'fallback:opencode-go');
    });

    test('DecisionRouter fails fast with 0 HTTP for opencode-go', () async {
      var httpCalled = false;
      final mockClient = MockClient((request) async {
        httpCalled = true;
        return http.Response('{}', 200);
      });
      final router = DecisionRouter(
        httpClient: mockClient,
        processEnvironment: const <String, String>{
          'OPENCODE_API_KEY': 'oc_sk_test',
        },
      );
      final res = await router.evaluate(
        DecisionRequest(
          model: const ModelIdentifier(
            provider: LlmProviderId.opencodeGo,
            modelName: 'deepseek-v4-pro',
          ),
          stateText: 'hello',
          questions: const <DecisionQuestion>[
            DecisionPredicateQuestion(
              id: 'q1',
              instructions: 'Is this ok?',
              trueDescription: 'Yes',
              falseDescription: 'No',
            ),
          ],
        ),
      );
      expect(httpCalled, isFalse);
      expect(res.ok, isFalse);
      expect(res.error!.reason, 'UNSUPPORTED_DECISION_PROVIDER');
      expect(res.error!.recoverable, isFalse);
    });
  });
}
