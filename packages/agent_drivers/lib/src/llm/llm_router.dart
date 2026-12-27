import 'dart:async';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_env_loader.dart';
import 'llm_provider_strategy.dart';
import 'models_config.dart';
import 'ollama_driver.dart';
import 'ollama_metadata_client.dart';
import 'open_ai_compat_preset.dart';
import 'provider_execution_queue.dart';
import 'reasoning_effort_mapper.dart';

/// Routes `LlmChatRequest` calls to the concrete [LlmDriver] matching `request.model.provider` ([D-008], [D-009]).
class LlmRouter {
  LlmRouter({
    required Map<LlmProviderId, LlmDriver> drivers,
    this.executionQueue,
  }) : _drivers = Map<LlmProviderId, LlmDriver>.unmodifiable(drivers);

  /// Creates a router pre-configured with all 8 built-in providers plus any dynamic
  /// `openai-compat` providers declared in [modelsConfig] ([D-402], [D-1305], [D-1907], [D-3203], [D-3205]).
  factory LlmRouter.withDefaults({
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    ProviderExecutionQueue? executionQueue,
    OllamaMetadataClient? ollamaMetadataClient,
    ModelsConfig? modelsConfig,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openCodeGoBaseUrl,
    String? openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
    ProviderBaseUrlOverrides? baseUrlOverrides,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
  }) {
    final effectiveRedactor = redactor ?? envLoader?.redactor ?? SecretRedactor();
    final effectiveEnv = envLoader ?? LlmEnvLoader(redactor: effectiveRedactor);
    final overrides = baseUrlOverrides ??
        ProviderBaseUrlOverrides(
          localOllamaBaseUrl: localOllamaBaseUrl,
          ollamaCloudBaseUrl: ollamaCloudBaseUrl,
          openRouterBaseUrl: openRouterBaseUrl,
          openAiBaseUrl: openAiBaseUrl,
          geminiBaseUrl: geminiBaseUrl,
          nousPortalBaseUrl: nousPortalBaseUrl,
          openCodeGoBaseUrl: openCodeGoBaseUrl,
          openAiCompatBaseUrl: openAiCompatBaseUrl,
          providerBaseUrls: providerBaseUrls,
        );

    final drivers = <LlmProviderId, LlmDriver>{
      for (final strategy in LlmProviderRegistry.allStrategies)
        strategy.providerId: strategy.createDefaultDriver(
          baseUrl: overrides.forProvider(strategy.providerId),
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          ollamaMetadataClient: ollamaMetadataClient,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
        ),
    };

    if (modelsConfig != null) {
      for (final cfg in modelsConfig.dynamicProviders) {
        final preset = OpenAiCompatProviderPreset.forDynamicProvider(cfg);
        drivers[cfg.provider] = PresetOpenAiCompatDriver(
          preset: preset,
          baseUrl: overrides.forProvider(cfg.provider) ?? cfg.baseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        );
      }
    }

    return LlmRouter(
      executionQueue: executionQueue,
      drivers: drivers,
    );
  }

  final Map<LlmProviderId, LlmDriver> _drivers;

  /// Optional daemon-shared priority queue arbitrating 1-step `sys_llm_chat` calls ([D-816]).
  final ProviderExecutionQueue? executionQueue;

  /// Looks up the registered driver for [providerId].
  LlmDriver? driverFor(LlmProviderId providerId) => _drivers[providerId];

  /// Resolves wire reasoning effort projection statically without issuing any HTTP calls ([D-1004], §3.2).
  ///
  /// For Ollama providers, consults the registered [OllamaDriver]'s warm in-memory `/api/show` cache
  /// (when unexpired) before falling back to the offline static family table.
  ReasoningEffortWireResolution resolveReasoningEffortStatic(
    ModelIdentifier model,
    ReasoningEffort? requested,
  ) {
    OllamaThinkingCapability? cachedCap;
    if (model.provider == LlmProviderId.localOllama ||
        model.provider == LlmProviderId.ollamaCloud) {
      final driver = _drivers[model.provider];
      if (driver is OllamaDriver) {
        cachedCap = driver.cachedThinkingCapability(model.modelName);
      }
    }
    return ReasoningEffortMapper.resolveStatic(
      model,
      requested,
      cachedOllamaCapability: cachedCap,
    );
  }

  /// Dispatches [request] to its configured provider driver.
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) {
    final driver = _drivers[request.model.provider];
    if (driver == null) {
      return Stream<LlmStreamEvent>.error(
        LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'UNREGISTERED_PROVIDER',
            message:
                'No LLM driver is registered for provider "${request.model.provider.id}".',
            recoverable: true,
          ),
        ),
      );
    }
    return driver.chatStream(request, cancelToken: cancelToken);
  }
}
