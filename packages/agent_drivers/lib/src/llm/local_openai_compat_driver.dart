import 'package:agent_kernel/agent_kernel.dart';

import 'open_ai_compat_driver.dart';
import 'provider_endpoint_registry.dart';

/// Local / self-hosted OpenAI-compatible Chat Completions driver (`openai-compat`) ([D-402], [D-403]).
///
/// Supports `llama.cpp` (`llama-server`), Strata, vLLM, and similar servers:
/// - Uses `OPENAI_COMPAT_BASE_URL` or constructor `baseUrl` (throws `EINVAL` when unset)
/// - Normalizes `/v1` and `/v1/chat/completions` without `/v1/v1` duplication
/// - Allows optional `OPENAI_COMPAT_API_KEY` via [OpenAiCompatDriver.resolveApiKey]
/// - Extracts `timings.cache_n` fallback via [OpenAiCompatDriver]
class LocalOpenAiCompatDriver extends OpenAiCompatDriver {
  LocalOpenAiCompatDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    super.requestTimeout,
  });

  @override
  LlmProviderId get providerId => LlmProviderId.openaiCompat;

  @override
  String get providerDisplayName => 'OpenAI-Compatible';

  @override
  String? get apiKeyEnvVarName => 'OPENAI_COMPAT_API_KEY';

  @override
  bool get requiresApiKey => false;

  /// Normalizes [rawBaseUrl] to `<normalized>/v1/chat/completions` without `/v1/v1` duplication.
  static Uri normalizeChatEndpoint(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeOpenAiCompatChatUri(rawBaseUrl);
  }

  /// Derives the server root URI (without `/v1` or `/chat/completions`) for `/props` probing.
  static Uri deriveRootUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.deriveOpenAiCompatRootUri(rawBaseUrl);
  }

  @override
  Uri resolveEndpoint() {
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
          LlmProviderId.openaiCompat,
          explicitBaseUrl: explicitBaseUrl,
          envLoader: envLoader,
        ) ??
        '';
    return normalizeChatEndpoint(raw);
  }
}
