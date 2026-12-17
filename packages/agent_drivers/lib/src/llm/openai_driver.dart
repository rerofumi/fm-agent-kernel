import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_env_loader.dart';
import 'llm_http_transport.dart';
import 'open_ai_compat_driver.dart';
import 'openai_responses_stream_parser.dart';
import 'openai_responses_wire_codec.dart';
import 'provider_endpoint_registry.dart';
import 'reasoning_effort_mapper.dart';

export 'openai_responses_stream_parser.dart' show OpenAiResponsesStreamParser;
export 'openai_responses_wire_codec.dart' show OpenAiResponsesWireCodec;

/// OpenAI `/v1/responses` SSE streaming driver ([D-402], [D-403], [D-605], [D-1304], [D-1909]).
///
/// Delegates request/usage/replay wire encoding to [OpenAiResponsesWireCodec] and
/// SSE / non-streaming response parsing to [OpenAiResponsesStreamParser], while
/// orchestrating the 1-time `stripReasoningReplay: true` fallback retry on HTTP 400
/// (`invalid_encrypted_content`).
class OpenAiDriver implements LlmDriver {
  OpenAiDriver({
    String? baseUrl,
    String? apiKey,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    this.requestTimeout = const Duration(seconds: 120),
  })  : explicitBaseUrl = baseUrl,
        explicitApiKey = apiKey,
        envLoader = envLoader,
        redactor = redactor ?? envLoader?.redactor ?? SecretRedactor(),
        _httpClientInit = httpClient {
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      this.redactor.registerSecret(apiKey);
    }
  }

  static const String defaultBaseUrl =
      ProviderEndpointRegistry.defaultOpenAiBaseUrl;

  /// Format tag stored inside `rawReasoningDetails` for stateless Responses API
  /// output replay.
  static const String reasoningDetailsFormat =
      OpenAiResponsesWireCodec.reasoningDetailsFormat;

  final String? explicitBaseUrl;
  final String? explicitApiKey;
  final LlmEnvLoader? envLoader;
  final SecretRedactor redactor;
  final http.Client? _httpClientInit;
  final Duration requestTimeout;

  late final LlmHttpTransport _transport = LlmHttpTransport(
    providerDisplayName: 'OpenAI',
    httpClient: _httpClientInit,
    redactor: redactor,
    requestTimeout: requestTimeout,
  );

  /// Underlying HTTP client managed by [_transport].
  http.Client get httpClient => _transport.httpClient;

  /// Returns `true` when [modelName] belongs to an OpenAI reasoning model family
  /// (`o1`, `o3`, `o4`, `gpt-5`, `gpt-6`, etc., case-insensitive).
  static bool isReasoningModel(String modelName) {
    return ReasoningEffortMapper.isOpenAiReasoningModel(modelName);
  }

  @override
  LlmProviderId get providerId => LlmProviderId.openai;

  String get providerDisplayName => 'OpenAI';

  String get apiKeyEnvVarName => 'OPENAI_API_KEY';

  /// Resolves the target OpenAI `/v1/responses` endpoint URI via [ProviderEndpointRegistry].
  Uri resolveEndpoint() {
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
          LlmProviderId.openai,
          explicitBaseUrl: explicitBaseUrl,
          envLoader: envLoader,
        ) ??
        defaultBaseUrl;
    return ProviderEndpointRegistry.normalizeOpenAiResponsesUri(raw);
  }

  /// Resolves the OpenAI API key, or returns `null` if unconfigured.
  String? resolveApiKey() {
    return ProviderEndpointRegistry.resolveApiKey(
      LlmProviderId.openai,
      explicitApiKey: explicitApiKey,
      envLoader: envLoader,
      redactor: redactor,
    );
  }

  /// Builds HTTP headers for the OpenAI Responses request.
  Map<String, String> buildHeaders(
    LlmChatRequest request, {
    String? apiKey,
  }) {
    return <String, String>{
      'Content-Type': 'application/json',
      'Accept': 'text/event-stream, application/json',
      if (apiKey != null && apiKey.isNotEmpty) 'Authorization': 'Bearer $apiKey',
    };
  }

  /// Converts [SyscallToolSchema] entries into flat Responses API function tool definitions.
  List<Map<String, dynamic>> buildTools(LlmChatRequest request) {
    return OpenAiResponsesWireCodec.buildTools(request);
  }

  /// Builds the OpenAI `/v1/responses` JSON payload ([D-402], [D-403], [D-605]).
  Map<String, dynamic> buildRequestBody(
    LlmChatRequest request, {
    bool stripReasoningReplay = false,
  }) {
    return OpenAiResponsesWireCodec.buildRequestBody(
      request,
      stripReasoningReplay: stripReasoningReplay,
    );
  }

  /// Extracts token and cache fields from an OpenAI Responses API `usage` map.
  static ParsedOpenAiUsage extractUsage(Map<String, dynamic> usage) {
    return OpenAiResponsesWireCodec.extractUsage(usage);
  }

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    if (request.model.provider != providerId) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PROVIDER_MISMATCH',
          message:
              '$providerDisplayName received model for ${request.model.provider.id}.',
        ),
      );
    }

    if (cancelToken?.isCancelled ?? false) {
      throw const LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'LLM request cancelled before dispatch.',
          recoverable: true,
        ),
      );
    }

    final apiKey = resolveApiKey();
    if (apiKey == null) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'MISSING_API_KEY',
          message: '$apiKeyEnvVarName is not configured for ${providerId.id}.',
          recoverable: true,
          hint: 'Set $apiKeyEnvVarName in environment or .agent_os/.env.',
        ),
      );
    }

    final endpoint = resolveEndpoint();
    final endpointStr = endpoint.toString();
    final headers = buildHeaders(request, apiKey: apiKey);
    final initialBody = buildRequestBody(request);
    final hasReplayedReasoning =
        OpenAiResponsesWireCodec.hasReplayedReasoningItem(initialBody);

    final stopwatch = Stopwatch()..start();
    var response = await _dispatchHttpRequest(
      endpoint: endpoint,
      endpointStr: endpointStr,
      headers: headers,
      body: initialBody,
      cancelToken: cancelToken,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      var errorBody = await _transport.readErrorBody(response);
      if (response.statusCode == 400 &&
          hasReplayedReasoning &&
          errorBody.contains('invalid_encrypted_content')) {
        final fallbackBody = buildRequestBody(
          request,
          stripReasoningReplay: true,
        );
        response = await _dispatchHttpRequest(
          endpoint: endpoint,
          endpointStr: endpointStr,
          headers: headers,
          body: fallbackBody,
          cancelToken: cancelToken,
        );
        if (response.statusCode < 200 || response.statusCode >= 300) {
          errorBody = await _transport.readErrorBody(response);
          throw mapHttpError(
            statusCode: response.statusCode,
            errorBody: errorBody,
            endpointStr: endpointStr,
            hasImageInput: request.hasImageInput,
            preflightVisionCapability: request.preflightVisionCapability,
          );
        }
      } else {
        throw mapHttpError(
          statusCode: response.statusCode,
          errorBody: errorBody,
          endpointStr: endpointStr,
          hasImageInput: request.hasImageInput,
          preflightVisionCapability: request.preflightVisionCapability,
        );
      }
    }

    if (!request.stream) {
      yield* OpenAiResponsesStreamParser.parseNonStreamingResponse(
        response.stream,
        providerDisplayName: providerDisplayName,
        redactor: redactor,
        stopwatch: stopwatch,
        endpointStr: endpointStr,
      );
      return;
    }

    yield* parseResponsesSseStream(
      response.stream,
      stopwatch: stopwatch,
      endpointStr: endpointStr,
      cancelToken: cancelToken,
    );
  }

  /// Parses an OpenAI `/v1/responses` SSE byte stream and guarantees
  /// [LlmToolCallEvent] and [LlmDoneEvent] emission on terminal event or EOF ([D-1304]).
  Stream<LlmStreamEvent> parseResponsesSseStream(
    Stream<List<int>> byteStream, {
    required Stopwatch stopwatch,
    required String endpointStr,
    CancellationToken? cancelToken,
  }) {
    return OpenAiResponsesStreamParser.parseResponsesSseStream(
      byteStream,
      transport: _transport,
      redactor: redactor,
      stopwatch: stopwatch,
      endpointStr: endpointStr,
      cancelToken: cancelToken,
    );
  }

  /// Maps non-2xx HTTP responses to structured [LlmDriverException] with secret redaction ([D-403], [D-1712]).
  LlmDriverException mapHttpError({
    required int statusCode,
    required String errorBody,
    required String endpointStr,
    bool hasImageInput = false,
    VisionCapability preflightVisionCapability = VisionCapability.unknown,
  }) {
    return _transport.mapHttpError(
      statusCode: statusCode,
      errorBody: errorBody,
      endpointStr: endpointStr,
      unauthorizedReason: 'AUTH_FAILED',
      hasImageInput: hasImageInput,
      preflightVisionCapability: preflightVisionCapability,
    );
  }

  /// Releases the internal HTTP client if owned by this driver.
  void close() {
    _transport.close();
  }

  Future<http.StreamedResponse> _dispatchHttpRequest({
    required Uri endpoint,
    required String endpointStr,
    required Map<String, String> headers,
    required Map<String, dynamic> body,
    CancellationToken? cancelToken,
  }) {
    final httpRequest = http.Request('POST', endpoint)
      ..headers.addAll(headers)
      ..body = jsonEncode(body);
    return _transport.send(
      httpRequest,
      cancelToken: cancelToken,
      endpointStr: endpointStr,
    );
  }
}
