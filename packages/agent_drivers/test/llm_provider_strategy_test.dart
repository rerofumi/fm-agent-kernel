import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('LlmProviderStrategy & LlmProviderRegistry ([D-1907])', () {
    test('registers all 8 providers with expected concurrency and timeout flags', () {
      final strategies = LlmProviderRegistry.allStrategies;
      expect(strategies.length, LlmProviderId.values.length);
      expect(
        strategies.map((s) => s.providerId).toSet(),
        equals(LlmProviderId.values.toSet()),
      );

      for (final provider in LlmProviderId.values) {
        final strategy = LlmProviderRegistry.strategyFor(provider);
        final isLocal = provider == LlmProviderId.localOllama ||
            provider == LlmProviderId.openaiCompat;
        expect(strategy.usesLocalTimeout, isLocal);
        expect(strategy.defaultMaxConcurrency, isLocal ? 1 : 4);
        expect(strategy.endpointSpec.providerId, provider);
      }
    });

    test('ProviderBaseUrlOverrides maps every provider override accurately', () {
      const overrides = ProviderBaseUrlOverrides(
        openRouterBaseUrl: 'https://or.example/api/v1',
        openAiBaseUrl: 'https://oa.example/v1',
        geminiBaseUrl: 'https://gem.example',
        ollamaCloudBaseUrl: 'https://oc.example',
        localOllamaBaseUrl: 'http://127.0.0.1:11434',
        openAiCompatBaseUrl: 'http://127.0.0.1:8080/v1',
        nousPortalBaseUrl: 'https://nous.example/v1',
        openCodeGoBaseUrl: 'https://opencode.example/inference/go/openai/v1',
      );

      expect(
        overrides.forProvider(LlmProviderId.openRouter),
        'https://or.example/api/v1',
      );
      expect(
        overrides.forProvider(LlmProviderId.openai),
        'https://oa.example/v1',
      );
      expect(
        overrides.forProvider(LlmProviderId.gemini),
        'https://gem.example',
      );
      expect(
        overrides.forProvider(LlmProviderId.ollamaCloud),
        'https://oc.example',
      );
      expect(
        overrides.forProvider(LlmProviderId.localOllama),
        'http://127.0.0.1:11434',
      );
      expect(
        overrides.forProvider(LlmProviderId.openaiCompat),
        'http://127.0.0.1:8080/v1',
      );
      expect(
        overrides.forProvider(LlmProviderId.nousPortal),
        'https://nous.example/v1',
      );
      expect(
        overrides.forProvider(LlmProviderId.opencodeGo),
        'https://opencode.example/inference/go/openai/v1',
      );
    });

    test('parses provider-specific catalog payloads accurately', () {
      final ollamaEntries = LlmProviderRegistry.strategyFor(
        LlmProviderId.localOllama,
      ).parseCatalogResponse(<String, dynamic>{
        'models': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'qwen3:8b',
            'capabilities': <String>['completion', 'vision'],
          },
          <String, dynamic>{
            'name': 'nomic-embed-text',
            'capabilities': <String>['embedding'],
          },
        ],
      });
      expect(ollamaEntries.length, 1);
      expect(ollamaEntries.single.id, 'local-ollama/qwen3:8b');
      expect(ollamaEntries.single.supportsVision, isTrue);

      final openAiEntries = LlmProviderRegistry.strategyFor(
        LlmProviderId.openai,
      ).parseCatalogResponse(<String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{'id': 'gpt-5'},
          <String, dynamic>{'id': 'whisper-1'},
          <String, dynamic>{'id': 'gpt-4o-realtime-preview'},
        ],
      });
      expect(openAiEntries.map((e) => e.modelName), equals(<String>['gpt-5']));

      final geminiEntries = LlmProviderRegistry.strategyFor(
        LlmProviderId.gemini,
      ).parseCatalogResponse(<String, dynamic>{
        'models': <Map<String, dynamic>>[
          <String, dynamic>{
            'name': 'models/gemini-2.5-pro',
            'displayName': 'Gemini 2.5 Pro',
            'supportedGenerationMethods': <String>['generateContent'],
          },
          <String, dynamic>{
            'name': 'models/text-embedding-004',
            'supportedGenerationMethods': <String>['embedContent'],
          },
        ],
      });
      expect(geminiEntries.length, 1);
      expect(geminiEntries.single.id, 'gemini/gemini-2.5-pro');

      final nousEntries = LlmProviderRegistry.strategyFor(
        LlmProviderId.nousPortal,
      ).parseCatalogResponse(<String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'hermes-4',
            'architecture': <String, dynamic>{
              'output_modalities': <String>['text'],
              'input_modalities': <String>['text', 'image'],
            },
          },
          <String, dynamic>{'id': 'hermes-4:batch'},
          <String, dynamic>{'id': 'text-embed-v1'},
        ],
      });
      expect(nousEntries.length, 1);
      expect(nousEntries.single.modelName, 'hermes-4');
      expect(nousEntries.single.supportsVision, isTrue);

      final openCodeGoEntries = LlmProviderRegistry.strategyFor(
        LlmProviderId.opencodeGo,
      ).parseCatalogResponse(<String, dynamic>{
        'data': <Map<String, dynamic>>[
          <String, dynamic>{
            'id': 'deepseek-v4-pro',
            'name': 'DeepSeek V4 Pro',
            'architecture': <String, dynamic>{
              'output_modalities': <String>['text'],
              'input_modalities': <String>['text', 'image'],
            },
          },
          <String, dynamic>{'id': 'text-embedding-3-large'},
        ],
      });
      expect(openCodeGoEntries.length, 1);
      expect(openCodeGoEntries.single.id, 'opencode-go/deepseek-v4-pro');
      expect(openCodeGoEntries.single.supportsVision, isTrue);
    });

    test('LlmRouter.withDefaults constructs all 8 concrete drivers via registry', () {
      final router = LlmRouter.withDefaults(
        baseUrlOverrides: const ProviderBaseUrlOverrides(
          openAiBaseUrl: 'https://custom-openai.example/v1',
          openCodeGoBaseUrl: 'https://custom-opencode.example/inference/go',
        ),
      );
      expect(router.driverFor(LlmProviderId.localOllama), isA<OllamaDriver>());
      expect(router.driverFor(LlmProviderId.ollamaCloud), isA<OllamaDriver>());
      expect(router.driverFor(LlmProviderId.openRouter), isA<OpenRouterDriver>());
      expect(router.driverFor(LlmProviderId.openai), isA<OpenAiDriver>());
      expect(router.driverFor(LlmProviderId.gemini), isA<GeminiDriver>());
      expect(router.driverFor(LlmProviderId.nousPortal), isA<NousPortalDriver>());
      expect(
        router.driverFor(LlmProviderId.opencodeGo),
        isA<OpenCodeGoDriver>(),
      );
      expect(
        router.driverFor(LlmProviderId.openaiCompat),
        isA<LocalOpenAiCompatDriver>(),
      );

      final openAi = router.driverFor(LlmProviderId.openai)! as OpenAiDriver;
      expect(
        openAi.resolveEndpoint().toString(),
        'https://custom-openai.example/v1/responses',
      );
      final openCodeGo =
          router.driverFor(LlmProviderId.opencodeGo)! as OpenCodeGoDriver;
      expect(
        openCodeGo.resolveEndpoint().toString(),
        'https://custom-opencode.example/inference/go/openai/v1/chat/completions',
      );
    });
  });
}
