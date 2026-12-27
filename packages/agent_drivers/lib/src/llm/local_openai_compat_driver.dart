import 'open_ai_compat_preset.dart';
import 'provider_endpoint_registry.dart';

/// Local / self-hosted OpenAI-compatible Chat Completions driver (`openai-compat`) ([D-402], [D-403], [D-3202]).
///
/// Thin preset-driven subclass of [PresetOpenAiCompatDriver] (does NOT extend
/// `GatewayOpenAiCompatDriver`) using [OpenAiCompatProviderPreset.openaiCompat].
class LocalOpenAiCompatDriver extends PresetOpenAiCompatDriver {
  LocalOpenAiCompatDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    super.requestTimeout,
  }) : super(preset: OpenAiCompatProviderPreset.openaiCompat);

  /// Normalizes [rawBaseUrl] to `<normalized>/v1/chat/completions` without `/v1/v1` duplication.
  static Uri normalizeChatEndpoint(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeOpenAiCompatChatUri(rawBaseUrl);
  }

  /// Derives the server root URI (without `/v1` or `/chat/completions`) for `/props` probing.
  static Uri deriveRootUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.deriveOpenAiCompatRootUri(rawBaseUrl);
  }
}
