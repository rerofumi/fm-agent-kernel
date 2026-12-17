import 'package:agent_kernel/agent_kernel.dart';

import 'gateway_cache_policy.dart';
import 'open_ai_compat_driver.dart';

/// Shared intermediate base class for OpenAI-compatible cloud gateways
/// (`OpenRouterDriver`, `NousPortalDriver`) ([D-1908]).
///
/// Centralizes:
/// - `x-session-id` sticky-routing HTTP header injection
/// - `session_id` request body injection
/// - Top-level `cache_control: {"type": "ephemeral"}` injection via [GatewayExplicitCachePolicy]
abstract class GatewayOpenAiCompatDriver extends OpenAiCompatDriver {
  GatewayOpenAiCompatDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    super.requestTimeout,
  });

  @override
  Map<String, String> buildHeaders(
    LlmChatRequest request, {
    String? apiKey,
  }) {
    final headers = super.buildHeaders(request, apiKey: apiKey);
    if (request.sessionUuid.trim().isNotEmpty) {
      headers['x-session-id'] = request.sessionUuid;
    }
    return headers;
  }

  @override
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final body = super.buildRequestBody(request);
    if (request.sessionUuid.trim().isNotEmpty) {
      body['session_id'] = request.sessionUuid;
    }
    if (GatewayExplicitCachePolicy.supportsTopLevelCacheControl(
      request.model.modelName,
    )) {
      body['cache_control'] = GatewayExplicitCachePolicy.ephemeralCacheControl;
    }
    return body;
  }
}
