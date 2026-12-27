import 'package:agent_kernel/agent_kernel.dart';

import 'open_ai_compat_driver.dart';
import 'provider_endpoint_registry.dart';

/// OpenCode Go (`opencode.ai/inference/go/openai/v1`) SSE streaming driver.
///
/// Extends [OpenAiCompatDriver] for OpenAI-compatible Chat Completions streaming, adding:
/// - `OPENCODE_API_KEY` (fallback `OPENCODE_GO_API_KEY`) Bearer authentication
/// - Stable per-conversation `x-opencode-session` header required by OpenCode Go
/// - Extraction & same-model echo-back of `reasoning_content` / `reasoning_details`
class OpenCodeGoDriver extends OpenAiCompatDriver {
  OpenCodeGoDriver({
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    super.requestTimeout,
  });

  static const String defaultBaseUrl =
      ProviderEndpointRegistry.defaultOpenCodeGoBaseUrl;

  @override
  LlmProviderId get providerId => LlmProviderId.opencodeGo;

  @override
  String get providerDisplayName => 'OpenCode Go';

  @override
  String get apiKeyEnvVarName => 'OPENCODE_API_KEY';

  @override
  SyscallResult<String?> resolveApiKey() {
    final key = ProviderEndpointRegistry.resolveApiKey(
      providerId,
      explicitApiKey: explicitApiKey,
      envLoader: envLoader,
      redactor: redactor,
    );
    if (key == null && requiresApiKey) {
      return const SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'MISSING_API_KEY',
          message: 'OPENCODE_API_KEY is not configured for opencode-go.',
          recoverable: true,
          hint: 'Set OPENCODE_API_KEY in environment or .agent_os/.env.',
        ),
      );
    }
    return SyscallResult<String?>.success(key);
  }

  @override
  Uri resolveEndpoint() {
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
          LlmProviderId.opencodeGo,
          explicitBaseUrl: explicitBaseUrl,
          envLoader: envLoader,
        ) ??
        defaultBaseUrl;
    return ProviderEndpointRegistry.normalizeOpenCodeGoChatUri(raw);
  }

  /// Builds OpenCode Go request headers including the stable per-conversation
  /// `x-opencode-session` header required by OpenCode Go inference endpoints.
  @override
  Map<String, String> buildHeaders(
    LlmChatRequest request, {
    String? apiKey,
  }) {
    final headers = super.buildHeaders(request, apiKey: apiKey);
    final sessionUuid = request.sessionUuid.trim();
    if (sessionUuid.isNotEmpty) {
      headers['x-opencode-session'] = sessionUuid;
    }
    return headers;
  }

  @override
  Object? buildRawReasoningDetails({
    required List<dynamic> collectedReasoningDetails,
    required Object? singleReasoningDetails,
    required StringBuffer thoughtBuffer,
  }) {
    final hasThought = thoughtBuffer.isNotEmpty;
    final hasDetails =
        collectedReasoningDetails.isNotEmpty || singleReasoningDetails != null;
    if (!hasThought && !hasDetails) {
      return null;
    }
    return Map<String, dynamic>.unmodifiable(<String, dynamic>{
      if (hasThought) 'reasoning_content': thoughtBuffer.toString(),
      if (collectedReasoningDetails.isNotEmpty)
        'reasoning_details':
            List<dynamic>.unmodifiable(collectedReasoningDetails)
      else
        'reasoning_details': ?singleReasoningDetails,
    });
  }

  @override
  List<Map<String, dynamic>> buildMessages(LlmChatRequest request) {
    final encoded = super.buildMessages(request);
    final msgs = request.prompt.messages;
    for (var i = 0; i < msgs.length && i < encoded.length; i++) {
      final msg = msgs[i];
      if (msg.role != ProjectedRole.assistant ||
          msg.rawReasoningDetails == null) {
        continue;
      }
      final raw = msg.rawReasoningDetails;
      if (raw is Map) {
        final reasoningContent = raw['reasoning_content'];
        if (reasoningContent is String && reasoningContent.isNotEmpty) {
          encoded[i]['reasoning_content'] = reasoningContent;
        }
        final reasoningDetails = raw['reasoning_details'];
        if (reasoningDetails != null) {
          encoded[i]['reasoning_details'] = reasoningDetails;
        }
      } else if (raw is String && raw.isNotEmpty) {
        encoded[i]['reasoning_content'] = raw;
      } else if (raw is List) {
        encoded[i]['reasoning_details'] = raw;
      }
    }
    return encoded;
  }
}
