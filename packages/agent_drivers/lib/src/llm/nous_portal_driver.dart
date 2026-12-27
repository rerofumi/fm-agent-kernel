import 'package:agent_kernel/agent_kernel.dart';

import 'gateway_open_ai_compat_driver.dart';
import 'open_ai_compat_preset.dart';
import 'provider_endpoint_registry.dart';

/// Nous Portal (`inference-api.nousresearch.com/v1`) SSE streaming driver ([D-402], [D-403], [D-603], [D-1908], [D-3202]).
///
/// Extends [GatewayOpenAiCompatDriver] for shared `x-session-id` / `session_id`
/// sticky routing and top-level `cache_control` injection, driven by
/// [OpenAiCompatProviderPreset.nousPortal].
class NousPortalDriver extends GatewayOpenAiCompatDriver {
  NousPortalDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    super.requestTimeout,
  });

  static const OpenAiCompatProviderPreset preset =
      OpenAiCompatProviderPreset.nousPortal;

  static const String defaultBaseUrl =
      ProviderEndpointRegistry.defaultNousPortalBaseUrl;

  @override
  LlmProviderId get providerId => preset.providerId;

  @override
  String get providerDisplayName => preset.displayName;

  @override
  String get apiKeyEnvVarName => preset.primaryApiKeyEnvVar!;

  @override
  Uri resolveEndpoint() {
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
          preset.providerId,
          explicitBaseUrl: explicitBaseUrl,
          envLoader: envLoader,
        ) ??
        defaultBaseUrl;
    return preset.normalizeChatUri(raw);
  }

  @override
  Object? buildRawReasoningDetails({
    required List<dynamic> collectedReasoningDetails,
    required Object? singleReasoningDetails,
    required StringBuffer thoughtBuffer,
  }) {
    return OpenAiCompatPresetCodec.buildRawReasoningDetails(
      collectedReasoningDetails: collectedReasoningDetails,
      singleReasoningDetails: singleReasoningDetails,
      thoughtBuffer: thoughtBuffer,
    );
  }

  @override
  List<Map<String, dynamic>> buildMessages(LlmChatRequest request) {
    final encoded = super.buildMessages(request);
    OpenAiCompatPresetCodec.applyReasoningEcho(
      encoded,
      request.prompt.messages,
    );
    return encoded;
  }
}
