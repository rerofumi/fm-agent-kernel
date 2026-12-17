import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

void main() {
  group('ModelFamilyCatalog ([D-1907])', () {
    test('identifies excluded non-chat OpenAI and embedding/rerank models', () {
      for (final excluded in const <String>[
        'whisper-1',
        'tts-1',
        'gpt-4o-mini-tts',
        'gpt-4o-realtime-preview',
        'gpt-4o-transcribe',
        'dall-e-3',
        'text-embedding-3-large',
        'omni-moderation-latest',
        'babbage-002',
        'davinci-002',
        'gpt-image-1',
        'sora-2',
      ]) {
        expect(
          ModelFamilyCatalog.isExcludedNonChatOpenAiFamily(excluded),
          isTrue,
          reason: '$excluded should be excluded',
        );
      }

      for (final chatModel in const <String>[
        'gpt-4o',
        'gpt-4.1',
        'gpt-5',
        'gpt-5.4-pro',
        'o3',
        'o4-mini',
      ]) {
        expect(
          ModelFamilyCatalog.isExcludedNonChatOpenAiFamily(chatModel),
          isFalse,
          reason: '$chatModel should be included',
        );
      }

      expect(
        ModelFamilyCatalog.isExcludedEmbeddingOrRerankFamily(
          'model:batch',
          excludeBatchSuffix: true,
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.isExcludedEmbeddingOrRerankFamily('bge-reranker-v2'),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.isExcludedEmbeddingOrRerankFamily('nomic-embed-text'),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.isExcludedEmbeddingOrRerankFamily('qwen3-coder'),
        isFalse,
      );
    });

    test('lookupReasoningSpec matches ReasoningEffortMapper across OpenAI, Gemini, Ollama', () {
      final openAiCases = <String, List<ReasoningEffort>?>{
        'gpt-4o': null,
        'o3': const <ReasoningEffort>[
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
        ],
        'gpt-5.4-pro': const <ReasoningEffort>[
          ReasoningEffort.medium,
          ReasoningEffort.high,
          ReasoningEffort.xhigh,
        ],
        'gpt-5.2': const <ReasoningEffort>[
          ReasoningEffort.off,
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
          ReasoningEffort.xhigh,
        ],
        'gpt-5.1': const <ReasoningEffort>[
          ReasoningEffort.off,
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
        ],
        'gpt-5.6': ReasoningEffort.values,
        'gpt-5-mini': const <ReasoningEffort>[
          ReasoningEffort.minimal,
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
        ],
        'gpt-6.1-sol': const <ReasoningEffort>[
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
          ReasoningEffort.xhigh,
          ReasoningEffort.max,
        ],
        'gpt-6-astra': const <ReasoningEffort>[
          ReasoningEffort.minimal,
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
          ReasoningEffort.xhigh,
          ReasoningEffort.max,
        ],
      };

      for (final entry in openAiCases.entries) {
        final spec = ModelFamilyCatalog.lookupReasoningSpec(
          LlmProviderId.openai,
          entry.key,
        );
        expect(spec?.supportedEfforts, equals(entry.value));
        expect(
          ReasoningEffortMapper.supportedLevelsForOpenAi(entry.key),
          equals(entry.value),
        );
      }

      expect(
        ModelFamilyCatalog.lookupReasoningSpec(
          LlmProviderId.gemini,
          'gemini-2.5-pro',
        ),
        isNull,
      );
      expect(
        ModelFamilyCatalog.lookupReasoningSpec(
          LlmProviderId.gemini,
          'models/gemini-3-pro-preview',
        )?.supportedEfforts,
        equals(const <ReasoningEffort>[
          ReasoningEffort.low,
          ReasoningEffort.high,
        ]),
      );
      expect(
        ModelFamilyCatalog.lookupReasoningSpec(
          LlmProviderId.gemini,
          'gemini-3-flash',
        )?.supportedEfforts,
        equals(const <ReasoningEffort>[
          ReasoningEffort.minimal,
          ReasoningEffort.low,
          ReasoningEffort.medium,
          ReasoningEffort.high,
        ]),
      );

      final gptOssSpec = ModelFamilyCatalog.lookupReasoningSpec(
        LlmProviderId.localOllama,
        'library/gpt-oss:20b',
      );
      expect(gptOssSpec?.ollamaThinkWireKind, OllamaThinkWireKind.levels);
      expect(gptOssSpec?.ollamaSupportsFalse, isFalse);

      final llama3Spec = ModelFamilyCatalog.lookupReasoningSpec(
        LlmProviderId.localOllama,
        'llama3.1:8b',
      );
      expect(llama3Spec?.ollamaThinkWireKind, OllamaThinkWireKind.none);

      final gemma4Spec = ModelFamilyCatalog.lookupReasoningSpec(
        LlmProviderId.ollamaCloud,
        'gemma4:27b',
      );
      expect(gemma4Spec?.ollamaThinkWireKind, OllamaThinkWireKind.booleanOnly);
    });

    test('lookupStaticVisionCapability, lookupStaticContextWindow, Gemini min cache, and Gateway cache control', () {
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.openai,
          'gpt-4o',
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.openai,
          'o3-mini',
        ),
        isFalse,
      );
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.gemini,
          'models/gemini-2.5-flash',
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.lookupStaticVisionCapability(
          LlmProviderId.openRouter,
          'openai/text-embedding-3-small',
        ),
        isFalse,
      );
      expect(
        VisionCapabilityResolver.resolveStaticFamily(
          const ModelIdentifier(
            provider: LlmProviderId.openai,
            modelName: 'gpt-5',
          ),
        ),
        VisionCapability.supported,
      );

      expect(
        ModelFamilyCatalog.lookupStaticContextWindow(
          LlmProviderId.openai,
          'gpt-4.1-mini',
        ),
        1047576,
      );
      expect(
        ModelFamilyCatalog.lookupStaticContextWindow(
          LlmProviderId.openai,
          'gpt-6-astra',
        ),
        272000,
      );
      expect(
        ModelFamilyCatalog.lookupStaticContextWindow(
          LlmProviderId.openai,
          'gpt-5',
        ),
        200000,
      );
      expect(
        ModelFamilyCatalog.lookupStaticContextWindow(
          LlmProviderId.openai,
          'gpt-4o',
        ),
        128000,
      );
      expect(
        ModelFamilyCatalog.lookupStaticContextWindow(
          LlmProviderId.gemini,
          'gemini-2.5-pro',
        ),
        isNull,
      );

      expect(
        ModelFamilyCatalog.lookupGeminiMinCacheTokens('models/gemini-2.5-flash'),
        1024,
      );
      expect(
        ModelFamilyCatalog.lookupGeminiMinCacheTokens('gemini-2.5-pro'),
        2048,
      );
      expect(
        GeminiDriver.resolveMinCacheTokens('gemini-2.5-flash'),
        1024,
      );

      expect(
        ModelFamilyCatalog.supportsGatewayTopLevelCacheControl(
          'anthropic/claude-sonnet-4',
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.supportsGatewayTopLevelCacheControl(
          'qwen/qwen3.5-plus',
        ),
        isTrue,
      );
      expect(
        ModelFamilyCatalog.supportsGatewayTopLevelCacheControl('openai/gpt-4o'),
        isFalse,
      );
      expect(
        GatewayExplicitCachePolicy.supportsTopLevelCacheControl(
          'anthropic/claude-opus-4',
        ),
        isTrue,
      );
    });
  });
}
