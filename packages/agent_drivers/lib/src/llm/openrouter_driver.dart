import 'package:agent_kernel/agent_kernel.dart';

import 'gateway_open_ai_compat_driver.dart';
import 'provider_endpoint_registry.dart';
import 'reasoning_effort_mapper.dart';

/// OpenRouter `/api/v1/chat/completions` SSE streaming driver ([D-009], [D-403], [D-602], [D-1908]).
///
/// Extends [GatewayOpenAiCompatDriver] for shared `x-session-id` / `session_id`
/// sticky routing and top-level `cache_control` injection, adding:
/// - App Attribution headers (`HTTP-Referer`, `X-Title`, `X-OpenRouter-Title`)
/// - OpenRouter `reasoning: {"effort": ...}` subfamily nearest-shift
/// - `reasoning_details` same-model echo-back
class OpenRouterDriver extends GatewayOpenAiCompatDriver {
  OpenRouterDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    this.httpReferer = defaultHttpReferer,
    this.xTitle = defaultXTitle,
    super.requestTimeout,
  });

  static const String defaultBaseUrl =
      ProviderEndpointRegistry.defaultOpenRouterBaseUrl;
  static const String defaultHttpReferer =
      'https://github.com/rerofumi/fm-agent-kernel';
  static const String defaultXTitle = 'fm-agent-kernel';

  final String? httpReferer;
  final String? xTitle;

  @override
  LlmProviderId get providerId => LlmProviderId.openRouter;

  @override
  String get providerDisplayName => 'OpenRouter';

  @override
  String get apiKeyEnvVarName => 'OPENROUTER_API_KEY';

  @override
  String get unauthorizedReason => 'UNAUTHORIZED';

  /// Resolves the `/chat/completions` endpoint URI via [ProviderEndpointRegistry].
  @override
  Uri resolveEndpoint() {
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
          LlmProviderId.openRouter,
          explicitBaseUrl: explicitBaseUrl,
          envLoader: envLoader,
        ) ??
        defaultBaseUrl;
    return ProviderEndpointRegistry.normalizeOpenRouterChatUri(raw);
  }

  /// Builds the OpenRouter request headers including Sticky Routing `x-session-id`
  /// (via [GatewayOpenAiCompatDriver]) and App Attribution (`HTTP-Referer`, `X-Title`, `X-OpenRouter-Title`)
  /// ([D-009], [D-602], [D-1104], [D-1908]).
  @override
  Map<String, String> buildHeaders(
    LlmChatRequest request, {
    String? apiKey,
  }) {
    final referer = httpReferer?.trim();
    final title = xTitle?.trim();
    return <String, String>{
      ...super.buildHeaders(request, apiKey: apiKey),
      if (referer != null && referer.isNotEmpty) 'HTTP-Referer': referer,
      if (title != null && title.isNotEmpty) ...<String, String>{
        'X-Title': title,
        'X-OpenRouter-Title': title,
      },
    };
  }

  /// Builds the OpenRouter `messages` array with `reasoning_details` echo-back ([D-602]).
  ///
  /// Keeps `content` as a plain `String` across all roles; prompt caching is controlled
  /// via top-level `cache_control` in [buildRequestBody].
  @override
  List<Map<String, dynamic>> buildMessages(LlmChatRequest request) {
    final encoded = super.buildMessages(request);
    final msgs = request.prompt.messages;
    for (var i = 0; i < msgs.length && i < encoded.length; i++) {
      final msg = msgs[i];
      if (msg.role == ProjectedRole.assistant &&
          msg.rawReasoningDetails != null) {
        encoded[i]['reasoning_details'] = msg.rawReasoningDetails;
      }
    }
    return encoded;
  }

  /// Emits OpenRouter `reasoning: {"effort": ...}` with zero-HTTP subfamily nearest-shift ([D-1005] §5.2).
  ///
  /// Never emits top-level `reasoning_effort` or Gemini `thinkingBudget` (`B-01`, `B-02`, `B-03`).
  @override
  void applyReasoningEffort(
    Map<String, dynamic> body,
    LlmChatRequest request,
  ) {
    final resolution = ReasoningEffortMapper.resolveOpenRouter(
      request.model.modelName,
      request.reasoningEffort,
    );
    if (resolution.action == ReasoningEffortWireAction.sendEffort) {
      body['reasoning'] = <String, dynamic>{
        'effort': resolution.wireValue,
      };
    }
  }
}
