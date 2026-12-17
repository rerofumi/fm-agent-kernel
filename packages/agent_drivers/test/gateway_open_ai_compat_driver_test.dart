import 'package:agent_drivers/llm_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:test/test.dart';

LlmChatRequest _makeRequest({
  required LlmProviderId provider,
  required String modelName,
  String sessionUuid = 'sess-sticky-01',
}) {
  return LlmChatRequest(
    sessionId: 'session-1',
    sessionUuid: sessionUuid,
    model: ModelIdentifier(provider: provider, modelName: modelName),
    prompt: ProjectedPrompt(
      messages: <ProjectedMessage>[
        ProjectedMessage(
          role: ProjectedRole.user,
          content: 'hello',
          segmentIndex: 2,
        ),
      ],
      tools: const <SyscallToolSchema>[],
    ),
    turnIndex: 0,
  );
}

void main() {
  group('GatewayOpenAiCompatDriver ([D-1908])', () {
    test('OpenRouterDriver and NousPortalDriver extend GatewayOpenAiCompatDriver while LocalOpenAiCompatDriver does not', () {
      final openRouter = OpenRouterDriver(apiKey: 'or-key');
      final nous = NousPortalDriver(apiKey: 'nous-key');
      final localCompat = LocalOpenAiCompatDriver(
        baseUrl: 'http://127.0.0.1:8080/v1',
      );

      expect(openRouter, isA<GatewayOpenAiCompatDriver>());
      expect(openRouter, isA<OpenAiCompatDriver>());
      expect(nous, isA<GatewayOpenAiCompatDriver>());
      expect(nous, isA<OpenAiCompatDriver>());
      expect(localCompat, isA<OpenAiCompatDriver>());
      expect(localCompat, isNot(isA<GatewayOpenAiCompatDriver>()));
    });

    test('injects x-session-id, session_id, and top-level cache_control consistently for cloud gateways only', () {
      final openRouter = OpenRouterDriver(apiKey: 'or-key');
      final nous = NousPortalDriver(apiKey: 'nous-key');
      final localCompat = LocalOpenAiCompatDriver(
        baseUrl: 'http://127.0.0.1:8080/v1',
      );

      final orAnthropicReq = _makeRequest(
        provider: LlmProviderId.openRouter,
        modelName: 'anthropic/claude-sonnet-4',
      );
      final orHeaders = openRouter.buildHeaders(orAnthropicReq, apiKey: 'or-key');
      final orBody = openRouter.buildRequestBody(orAnthropicReq);
      expect(orHeaders['x-session-id'], 'sess-sticky-01');
      expect(orHeaders['HTTP-Referer'], OpenRouterDriver.defaultHttpReferer);
      expect(orHeaders['X-OpenRouter-Title'], OpenRouterDriver.defaultXTitle);
      expect(orBody['session_id'], 'sess-sticky-01');
      expect(orBody['cache_control'], equals(<String, dynamic>{'type': 'ephemeral'}));

      final nousQwenReq = _makeRequest(
        provider: LlmProviderId.nousPortal,
        modelName: 'qwen/qwen3.5-plus',
      );
      final nousHeaders = nous.buildHeaders(nousQwenReq, apiKey: 'nous-key');
      final nousBody = nous.buildRequestBody(nousQwenReq);
      expect(nousHeaders['x-session-id'], 'sess-sticky-01');
      expect(nousBody['session_id'], 'sess-sticky-01');
      expect(
        nousBody['cache_control'],
        equals(<String, dynamic>{'type': 'ephemeral'}),
      );

      final nonCachedReq = _makeRequest(
        provider: LlmProviderId.openRouter,
        modelName: 'openai/gpt-4o',
        sessionUuid: '   ',
      );
      final nonCachedHeaders = openRouter.buildHeaders(nonCachedReq, apiKey: 'or-key');
      final nonCachedBody = openRouter.buildRequestBody(nonCachedReq);
      expect(nonCachedHeaders.containsKey('x-session-id'), isFalse);
      expect(nonCachedBody.containsKey('session_id'), isFalse);
      expect(nonCachedBody.containsKey('cache_control'), isFalse);

      final localReq = _makeRequest(
        provider: LlmProviderId.openaiCompat,
        modelName: 'anthropic/claude-sonnet-4',
      );
      final localHeaders = localCompat.buildHeaders(localReq);
      final localBody = localCompat.buildRequestBody(localReq);
      expect(localHeaders.containsKey('x-session-id'), isFalse);
      expect(localBody.containsKey('session_id'), isFalse);
      expect(localBody.containsKey('cache_control'), isFalse);
    });
  });
}
