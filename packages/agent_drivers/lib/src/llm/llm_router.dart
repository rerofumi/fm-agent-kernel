import 'dart:async';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'gemini_driver.dart';
import 'llm_env_loader.dart';
import 'local_openai_compat_driver.dart';
import 'nous_portal_driver.dart';
import 'ollama_driver.dart';
import 'ollama_metadata_client.dart';
import 'openai_driver.dart';
import 'openrouter_driver.dart';
import 'provider_execution_queue.dart';
import 'reasoning_effort_mapper.dart';

/// Routes `LlmChatRequest` calls to the concrete [LlmDriver] matching `request.model.provider` ([D-008], [D-009]).
class LlmRouter {
  LlmRouter({
    required Map<LlmProviderId, LlmDriver> drivers,
    this.executionQueue,
  }) : _drivers = Map<LlmProviderId, LlmDriver>.unmodifiable(drivers);

  /// Creates a router pre-configured with all 7 providers (`local-ollama`, `ollama-cloud`,
  /// `openrouter`, `openai`, `gemini`, `nous-portal`, `openai-compat`) ([D-402], [D-1305]).
  factory LlmRouter.withDefaults({
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    ProviderExecutionQueue? executionQueue,
    OllamaMetadataClient? ollamaMetadataClient,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openAiCompatBaseUrl,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
  }) {
    final effectiveRedactor = redactor ?? envLoader?.redactor ?? SecretRedactor();
    final effectiveEnv = envLoader ?? LlmEnvLoader(redactor: effectiveRedactor);

    return LlmRouter(
      executionQueue: executionQueue,
      drivers: <LlmProviderId, LlmDriver>{
        LlmProviderId.localOllama: OllamaDriver.local(
          baseUrl: localOllamaBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          metadataClient: ollamaMetadataClient,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.ollamaCloud: OllamaDriver.cloud(
          baseUrl: ollamaCloudBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          metadataClient: ollamaMetadataClient,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.openRouter: OpenRouterDriver(
          baseUrl: openRouterBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.openai: OpenAiDriver(
          baseUrl: openAiBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.gemini: GeminiDriver(
          baseUrl: geminiBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.nousPortal: NousPortalDriver(
          baseUrl: nousPortalBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
        LlmProviderId.openaiCompat: LocalOpenAiCompatDriver(
          baseUrl: openAiCompatBaseUrl,
          envLoader: effectiveEnv,
          redactor: effectiveRedactor,
          httpClient: httpClient,
          requestTimeout: requestTimeout,
        ),
      },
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
