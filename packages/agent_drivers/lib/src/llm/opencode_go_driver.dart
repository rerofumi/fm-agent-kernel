import 'open_ai_compat_preset.dart';
import 'provider_endpoint_registry.dart';

/// OpenCode Go (`opencode.ai/inference/go/openai/v1`) SSE streaming driver ([D-3202]).
///
/// Thin preset-driven subclass of [PresetOpenAiCompatDriver] using
/// [OpenAiCompatProviderPreset.opencodeGo].
class OpenCodeGoDriver extends PresetOpenAiCompatDriver {
  OpenCodeGoDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    super.requestTimeout,
  }) : super(preset: OpenAiCompatProviderPreset.opencodeGo);

  static const String defaultBaseUrl =
      ProviderEndpointRegistry.defaultOpenCodeGoBaseUrl;
}
