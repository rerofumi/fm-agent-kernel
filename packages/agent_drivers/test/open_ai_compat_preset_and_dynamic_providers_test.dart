import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

LlmChatRequest _makeChatRequest({
  required LlmProviderId provider,
  required String modelName,
  List<ProjectedMessage>? messages,
}) {
  return LlmChatRequest(
    sessionId: 'sess-dyn-1',
    sessionUuid: 'uuid-dyn-1',
    model: ModelIdentifier(provider: provider, modelName: modelName),
    prompt: ProjectedPrompt(
      messages: messages ??
          <ProjectedMessage>[
            ProjectedMessage(
              role: ProjectedRole.user,
              content: 'hello',
              segmentIndex: 2,
            ),
          ],
      tools: const <SyscallToolSchema>[],
    ),
    turnIndex: 0,
  );
}

void main() {
  late Directory emptyDir;

  setUp(() {
    emptyDir = Directory.systemTemp.createTempSync('agent_drivers_dyn_');
  });

  tearDown(() {
    if (emptyDir.existsSync()) {
      emptyDir.deleteSync(recursive: true);
    }
  });

  group('REQ-01: OpenAiCompatProviderPreset & built-in compatibility ([D-3202])', () {
    test('builtinPresets declares nous-portal, opencode-go, and openai-compat accurately', () {
      final presets = OpenAiCompatProviderPreset.builtinPresets;
      expect(presets.length, 3);
      expect(
        presets.keys.toSet(),
        equals(<LlmProviderId>{
          LlmProviderId.nousPortal,
          LlmProviderId.opencodeGo,
          LlmProviderId.openaiCompat,
        }),
      );

      final nous = presets[LlmProviderId.nousPortal]!;
      expect(nous.isLocal, isFalse);
      expect(nous.sessionHeaderName, 'x-session-id');
      expect(nous.includeSessionIdInBody, isTrue);
      expect(nous.enableGatewayCacheControl, isTrue);
      expect(nous.echoReasoningContent, isTrue);
      expect(nous.excludeBatchSuffixInCatalog, isTrue);
      expect(nous.supportsDecisions, isFalse);

      final ocg = presets[LlmProviderId.opencodeGo]!;
      expect(ocg.isLocal, isFalse);
      expect(ocg.sessionHeaderName, 'x-opencode-session');
      expect(ocg.includeSessionIdInBody, isFalse);
      expect(ocg.enableGatewayCacheControl, isFalse);
      expect(ocg.echoReasoningContent, isTrue);
      expect(ocg.includeModelDisplayNameInCatalog, isTrue);
      expect(ocg.useOpenCodeGoEndpoints, isTrue);
      expect(ocg.supportsDecisions, isFalse);

      final compat = presets[LlmProviderId.openaiCompat]!;
      expect(compat.isLocal, isTrue);
      expect(compat.requiresApiKey, isFalse);
      expect(compat.echoReasoningContent, isFalse);
      expect(compat.normalizeLoopback, isTrue);
      expect(compat.supportsDecisions, isTrue);
    });

    test('preserves driver class hierarchy and static helpers', () {
      final nous = NousPortalDriver(apiKey: 'nous-key');
      final ocg = OpenCodeGoDriver(apiKey: 'ocg-key');
      final local = LocalOpenAiCompatDriver(baseUrl: 'http://127.0.0.1:8080/v1');

      expect(nous, isA<GatewayOpenAiCompatDriver>());
      expect(ocg, isA<PresetOpenAiCompatDriver>());
      expect(local, isA<PresetOpenAiCompatDriver>());
      expect(local, isNot(isA<GatewayOpenAiCompatDriver>()));
      expect(
        LocalOpenAiCompatDriver.normalizeChatEndpoint('0.0.0.0:8080/v1').toString(),
        'http://127.0.0.1:8080/v1/chat/completions',
      );
      expect(
        LocalOpenAiCompatDriver.deriveRootUri('http://127.0.0.1:8080/v1/chat/completions')
            .toString(),
        'http://127.0.0.1:8080',
      );
    });

    test('PresetOpenAiCompatDriver honors echoReasoningContent flag', () {
      final dynId = LlmProviderId.tryParse('my-vllm')!;
      final echoDriver = PresetOpenAiCompatDriver(
        preset: OpenAiCompatProviderPreset.forDynamicProvider(
          ProviderModelsConfig(
            provider: dynId,
            type: 'openai-compat',
            baseUrl: 'http://127.0.0.1:8000/v1',
            echoReasoningContent: true,
          ),
        ),
      );
      final silentDriver = PresetOpenAiCompatDriver(
        preset: OpenAiCompatProviderPreset.forDynamicProvider(
          ProviderModelsConfig(
            provider: dynId,
            type: 'openai-compat',
            baseUrl: 'http://127.0.0.1:8000/v1',
            echoReasoningContent: false,
          ),
        ),
      );

      final req = _makeChatRequest(
        provider: dynId,
        modelName: 'qwen2.5-coder',
        messages: <ProjectedMessage>[
          ProjectedMessage(
            role: ProjectedRole.assistant,
            content: 'done',
            segmentIndex: 2,
            rawReasoningDetails: const <String, dynamic>{
              'reasoning_content': 'internal chain',
            },
          ),
        ],
      );

      final echoed = echoDriver.buildMessages(req);
      expect(echoed.single['reasoning_content'], 'internal chain');

      final notEchoed = silentDriver.buildMessages(req);
      expect(notEchoed.single.containsKey('reasoning_content'), isFalse);
    });
  });

  group('REQ-02: ProviderBaseUrlOverrides & ModelPolicy providerBaseUrls ([D-3203])', () {
    test('providerBaseUrls overrides legacy fields and supports dynamic IDs', () {
      final myVllm = LlmProviderId.tryParse('my-vllm')!;
      const overrides = ProviderBaseUrlOverrides(
        localOllamaBaseUrl: 'http://127.0.0.1:11434',
        openAiCompatBaseUrl: 'http://127.0.0.1:8080/v1',
        providerBaseUrls: <String, String>{
          'local-ollama': 'http://127.0.0.1:11435',
          'my-vllm': 'http://127.0.0.1:8001/v1',
        },
      );

      expect(
        overrides.forProvider(LlmProviderId.localOllama),
        'http://127.0.0.1:11435',
      );
      expect(
        overrides.forProvider(LlmProviderId.openaiCompat),
        'http://127.0.0.1:8080/v1',
      );
      expect(
        overrides.forProvider(myVllm),
        'http://127.0.0.1:8001/v1',
      );
    });
  });

  group('REQ-04: models.json dynamic providers & security ([D-3204])', () {
    test('parses multiple dynamic openai-compat providers with local/remote defaults', () {
      const rawJson = '''
{
  "providers": {
    "my-vllm": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:8000/v1",
      "apiKeyEnv": "MY_VLLM_KEY",
      "models": ["qwen2.5-coder", "my-vllm/llama-3.3"]
    },
    "remote-gw": {
      "type": "openai-compat",
      "baseUrl": "https://gw.example/v1",
      "apiKeyEnv": "REMOTE_GW_KEY",
      "local": false,
      "echoReasoningContent": true,
      "autoFetch": false,
      "models": ["deepseek-r1"]
    },
    "fast-local": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:9000/v1",
      "maxConcurrentRequests": 3
    }
  }
}
''';

      final res = ModelsConfig.parseJsonString(rawJson);
      expect(res.warnings, isEmpty);

      final myVllm = LlmProviderId.tryParse('my-vllm')!;
      final remoteGw = LlmProviderId.tryParse('remote-gw')!;
      final fastLocal = LlmProviderId.tryParse('fast-local')!;
      final undeclared = LlmProviderId.tryParse('ghost-provider')!;

      expect(res.config.hasProvider(myVllm), isTrue);
      expect(res.config.hasProvider(remoteGw), isTrue);
      expect(res.config.hasProvider(undeclared), isFalse);
      expect(res.config.dynamicProviders.length, 3);
      expect(
        res.config.configuredProviderIds,
        containsAll(<LlmProviderId>[myVllm, remoteGw, fastLocal]),
      );

      final vllmCfg = res.config.forProvider(myVllm);
      expect(vllmCfg.isLocal, isTrue);
      expect(vllmCfg.apiKeyEnv, 'MY_VLLM_KEY');
      expect(vllmCfg.effectiveMaxConcurrentRequests, 1);
      expect(vllmCfg.models, equals(<String>['qwen2.5-coder', 'llama-3.3']));

      final gwCfg = res.config.forProvider(remoteGw);
      expect(gwCfg.isLocal, isFalse);
      expect(gwCfg.apiKeyEnv, 'REMOTE_GW_KEY');
      expect(gwCfg.echoReasoningContent, isTrue);
      expect(gwCfg.autoFetch, isFalse);
      expect(gwCfg.effectiveMaxConcurrentRequests, 4);

      expect(res.config.forProvider(fastLocal).effectiveMaxConcurrentRequests, 3);

      // Undeclared dynamic provider returns disabled defaults.
      final ghostCfg = res.config.forProvider(undeclared);
      expect(ghostCfg.enable, isFalse);
      expect(ghostCfg.autoFetch, isFalse);

      // ModelPolicy rejects undeclared dynamic provider with UNKNOWN_PROVIDER.
      final policy = ModelPolicy(
        config: res.config,
        envLoader: LlmEnvLoader(
          currentDirectoryPath: emptyDir.path,
          processEnvironment: const <String, String>{},
        ),
      );
      final err = policy.validateModel(
        ModelIdentifier(provider: undeclared, modelName: 'x'),
      );
      expect(err, isNotNull);
      expect(err!.code, SyscallErrorCode.einval);
      expect(err.reason, 'UNKNOWN_PROVIDER');
    });

    test('rejects all 7 raw secret keys in providers.<id> without leaking secret values or breaking other providers', () {
      const secretValue = 'SUPER_SECRET_RAW_VALUE_987654321';
      final forbiddenKeys = <String>[
        'apiKey',
        'api_key',
        'token',
        'access_token',
        'secret',
        'Authorization',
        'BEARER',
      ];

      for (final badKey in forbiddenKeys) {
        final rawJson = jsonEncode(<String, dynamic>{
          'providers': <String, dynamic>{
            'bad-prov': <String, dynamic>{
              'type': 'openai-compat',
              'baseUrl': 'http://127.0.0.1:8000/v1',
              badKey: secretValue,
            },
            'good-prov': <String, dynamic>{
              'type': 'openai-compat',
              'baseUrl': 'http://127.0.0.1:8001/v1',
            },
          },
        });

        final res = ModelsConfig.parseJsonString(rawJson);
        final badId = LlmProviderId.tryParse('bad-prov')!;
        final goodId = LlmProviderId.tryParse('good-prov')!;

        expect(res.config.hasProvider(badId), isFalse, reason: 'badKey=$badKey');
        expect(res.config.hasProvider(goodId), isTrue, reason: 'badKey=$badKey');
        expect(
          res.warnings.any((w) => w.contains('RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON')),
          isTrue,
          reason: 'badKey=$badKey',
        );
        expect(
          res.warnings.any((w) => w.contains(secretValue)),
          isFalse,
          reason: 'Secret value leaked for badKey=$badKey',
        );
      }
    });

    test('fail-safe isolates invalid apiKeyEnv, invalid baseUrl, unknown type, and undeclared decision provider', () {
      const rawJson = '''
{
  "providers": {
    "bad-env": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:8000/v1",
      "apiKeyEnv": "sk-not-an-env-var"
    },
    "bad-url": {
      "type": "openai-compat",
      "baseUrl": "ftp://invalid-scheme.example/v1",
      "local": false
    },
    "bad-type": {
      "type": "anthropic-custom",
      "baseUrl": "https://example.com"
    },
    "good-vllm": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:8002/v1"
    }
  },
  "decision": {
    "model": "undeclared-dyn/judge-v1"
  }
}
''';

      final res = ModelsConfig.parseJsonString(rawJson);
      expect(res.config.hasProvider(LlmProviderId.tryParse('bad-env')!), isFalse);
      expect(res.config.hasProvider(LlmProviderId.tryParse('bad-url')!), isFalse);
      expect(res.config.hasProvider(LlmProviderId.tryParse('bad-type')!), isFalse);
      expect(res.config.hasProvider(LlmProviderId.tryParse('good-vllm')!), isTrue);
      expect(res.config.decision, isNull);
      expect(
        res.warnings.any((w) => w.contains('INVALID_PROVIDER_API_KEY_ENV')),
        isTrue,
      );
      expect(
        res.warnings.any((w) => w.contains('INVALID_PROVIDER_BASE_URL')),
        isTrue,
      );
      expect(
        res.warnings.any((w) => w.contains('INVALID_DECISION_MODEL')),
        isTrue,
      );
    });
  });

  group('REQ-05: Dynamic openai-compat end-to-end (Catalog, Router, ContextWindow, Queue, Reasoning, Vision) ([D-3205])', () {
    test('ModelCatalogService fetches multiple dynamic providers in parallel and registers apiKeyEnv in SecretRedactor', () async {
      final capturedAuth = <String, String?>{};
      final client = MockClient((http.Request req) async {
        capturedAuth[req.url.host] = req.headers['Authorization'];
        if (req.url.host == 'vllm.local') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{'id': 'qwen2.5-coder'},
                <String, dynamic>{'id': 'bge-embed-large'},
              ],
            }),
            200,
          );
        }
        if (req.url.host == 'gw.remote') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'vision-pro',
                  'architecture': <String, dynamic>{
                    'output_modalities': <String>['text'],
                    'input_modalities': <String>['text', 'image'],
                  },
                },
              ],
            }),
            200,
          );
        }
        return http.Response('not found', 404);
      });

      final parsed = ModelsConfig.parseJsonString('''
{
  "providers": {
    "local-ollama": { "enable": false },
    "my-vllm": {
      "type": "openai-compat",
      "baseUrl": "http://vllm.local:8000/v1",
      "apiKeyEnv": "MY_VLLM_KEY",
      "local": true,
      "models": ["manual-model"]
    },
    "remote-gw": {
      "type": "openai-compat",
      "baseUrl": "https://gw.remote/v1",
      "apiKeyEnv": "REMOTE_GW_KEY",
      "local": false
    }
  }
}
''').config;

      final redactor = SecretRedactor();
      final envLoader = LlmEnvLoader(
        currentDirectoryPath: emptyDir.path,
        redactor: redactor,
        processEnvironment: const <String, String>{
          'MY_VLLM_KEY': 'vllm-secret-111',
          'REMOTE_GW_KEY': 'remote-secret-222',
        },
      );
      final policy = ModelPolicy(config: parsed, envLoader: envLoader);
      final catalog = ModelCatalogService(
        httpClient: client,
        redactor: redactor,
      );

      final options = await catalog.resolveOptions(policy);
      final ids = options.map((e) => e.id).toList();

      expect(
        ids,
        equals(<String>[
          'my-vllm/manual-model',
          'my-vllm/qwen2.5-coder',
          'remote-gw/vision-pro',
        ]),
      );
      expect(capturedAuth['vllm.local'], 'Bearer vllm-secret-111');
      expect(capturedAuth['gw.remote'], 'Bearer remote-secret-222');
      expect(redactor.redactString('leak vllm-secret-111'), isNot(contains('vllm-secret-111')));
      expect(redactor.redactString('leak remote-secret-222'), isNot(contains('remote-secret-222')));
      expect(
        catalog.cachedSupportsVision(
          ModelIdentifier(
            provider: LlmProviderId.tryParse('remote-gw')!,
            modelName: 'vision-pro',
          ),
        ),
        isTrue,
      );
    });

    test('LlmRouter.withDefaults auto-registers dynamic providers, honors providerBaseUrls, and streams responses', () async {
      final seenUris = <Uri>[];
      final client = MockClient.streaming((http.BaseRequest req, _) async {
        seenUris.add(req.url);
        final sse = 'data: ${jsonEncode(<String, dynamic>{
              'choices': <Map<String, dynamic>>[
                <String, dynamic>{
                  'delta': <String, dynamic>{'content': 'hello from ${req.url.port}'},
                  'finish_reason': 'stop',
                },
              ],
            })}\n\ndata: [DONE]\n\n';
        return http.StreamedResponse(
          Stream<List<int>>.value(utf8.encode(sse)),
          200,
          headers: const <String, String>{'content-type': 'text/event-stream'},
        );
      });

      final cfg = ModelsConfig.parseJsonString('''
{
  "providers": {
    "my-vllm": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:8000/v1",
      "apiKeyEnv": "MY_VLLM_KEY"
    }
  }
}
''').config;

      final envLoader = LlmEnvLoader(
        currentDirectoryPath: emptyDir.path,
        processEnvironment: const <String, String>{
          'MY_VLLM_KEY': 'vllm-stream-key',
        },
      );

      final router = LlmRouter.withDefaults(
        modelsConfig: cfg,
        envLoader: envLoader,
        httpClient: client,
        providerBaseUrls: const <String, String>{
          'my-vllm': 'http://127.0.0.1:8009/v1',
        },
      );

      final myVllm = LlmProviderId.tryParse('my-vllm')!;
      expect(router.driverFor(myVllm), isA<PresetOpenAiCompatDriver>());

      final events = await router
          .chatStream(_makeChatRequest(provider: myVllm, modelName: 'qwen'))
          .toList();
      final done = events.whereType<LlmDoneEvent>().single;
      expect(done.response.content, 'hello from 8009');
      expect(seenUris.single.toString(), 'http://127.0.0.1:8009/v1/chat/completions');

      // Undeclared dynamic provider is rejected with UNREGISTERED_PROVIDER.
      final ghost = LlmProviderId.tryParse('unregistered-dyn')!;
      await expectLater(
        router.chatStream(_makeChatRequest(provider: ghost, modelName: 'x')).toList(),
        throwsA(
          isA<LlmDriverException>().having(
            (e) => e.error.reason,
            'reason',
            'UNREGISTERED_PROVIDER',
          ),
        ),
      );
    });

    test('ContextWindowResolver avoids cache collision for same model name across dynamic providers and respects local vs remote fallbacks', () async {
      final client = MockClient((http.Request req) async {
        if (req.url.host == 'vllm1.local' && req.url.path == '/props') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'default_generation_settings': <String, dynamic>{'n_ctx': 16384},
            }),
            200,
          );
        }
        if (req.url.host == 'gw2.remote' && req.url.path == '/v1/models') {
          return http.Response(
            jsonEncode(<String, dynamic>{
              'data': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'shared-model',
                  'context_length': 262144,
                },
              ],
            }),
            200,
          );
        }
        return http.Response('error', 500);
      });

      final cfg = ModelsConfig.parseJsonString('''
{
  "providers": {
    "vllm-a": {
      "type": "openai-compat",
      "baseUrl": "http://vllm1.local:8000/v1",
      "local": true
    },
    "gw-b": {
      "type": "openai-compat",
      "baseUrl": "https://gw2.remote/v1",
      "local": false
    },
    "vllm-fallback": {
      "type": "openai-compat",
      "baseUrl": "http://down.local:8000/v1",
      "local": true
    },
    "gw-fallback": {
      "type": "openai-compat",
      "baseUrl": "https://down.remote/v1",
      "local": false
    }
  }
}
''').config;

      final resolver = ContextWindowResolver(
        modelsConfig: cfg,
        httpClient: client,
      );

      final specA = await resolver.resolve(
        ModelIdentifier(
          provider: LlmProviderId.tryParse('vllm-a')!,
          modelName: 'shared-model',
        ),
      );
      final specB = await resolver.resolve(
        ModelIdentifier(
          provider: LlmProviderId.tryParse('gw-b')!,
          modelName: 'shared-model',
        ),
      );
      expect(specA.contextWindowTokens, 16384);
      expect(specA.source, 'vllm-a:/props');
      expect(specB.contextWindowTokens, 262144);
      expect(specB.source, 'gw-b:/v1/models');

      final localFallback = await resolver.resolve(
        ModelIdentifier(
          provider: LlmProviderId.tryParse('vllm-fallback')!,
          modelName: 'unknown',
        ),
      );
      final remoteFallback = await resolver.resolve(
        ModelIdentifier(
          provider: LlmProviderId.tryParse('gw-fallback')!,
          modelName: 'unknown',
        ),
      );
      expect(localFallback.contextWindowTokens, 32768);
      expect(remoteFallback.contextWindowTokens, 131072);
    });

    test('ProviderExecutionQueue, ReasoningEffortMapper, and ModelFamilyCatalog support dynamic providers', () {
      final cfg = ModelsConfig.parseJsonString('''
{
  "providers": {
    "my-vllm": {
      "type": "openai-compat",
      "baseUrl": "http://127.0.0.1:8000/v1",
      "local": true
    },
    "remote-gw": {
      "type": "openai-compat",
      "baseUrl": "https://gw.example/v1",
      "local": false
    }
  }
}
''').config;

      final queue = ProviderExecutionQueue()..applyModelsConfig(cfg);
      final status = queue.snapshotStatus();
      expect(status['my-vllm']?.maxConcurrent, 1);
      expect(status['remote-gw']?.maxConcurrent, 4);

      final myVllm = LlmProviderId.tryParse('my-vllm')!;
      final bucketSameOrigin = ProviderExecutionQueue.resolveDecisionQueueBucket(
        decision: DecisionModelConfig(
          model: ModelIdentifier(provider: myVllm, modelName: 'judge'),
          baseUrl: 'http://127.0.0.1:8005/v1',
        ),
        modelsConfig: cfg,
        providerBaseUrls: const <String, String>{
          'my-vllm': 'http://127.0.0.1:8005/v1',
        },
      );
      expect(bucketSameOrigin.bucketId, 'my-vllm');
      expect(bucketSameOrigin.isDedicated, isFalse);

      final effort = ReasoningEffortMapper.resolveStatic(
        ModelIdentifier(provider: myVllm, modelName: 'qwen'),
        ReasoningEffort.high,
      );
      expect(effort.action, ReasoningEffortWireAction.sendEffort);
      expect(effort.wireField, 'reasoning_effort');
      expect(effort.wireValue, 'high');

      expect(ModelFamilyCatalog.lookupReasoningSpec(myVllm, 'qwen'), isNull);
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(myVllm, 'bge-embed'),
        isFalse,
      );
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(myVllm, 'qwen'),
        isNull,
      );
    });
  });
}
