import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_env_loader.dart';
import 'llm_http_transport.dart';
import 'llm_sse_decoder.dart';
import 'provider_endpoint_registry.dart';
import 'reasoning_effort_mapper.dart';

/// Parsed token, cache, and cost telemetry from an OpenAI-compatible `usage` object ([D-403]).
class ParsedOpenAiUsage {
  const ParsedOpenAiUsage({
    required this.promptTokens,
    required this.completionTokens,
    required this.totalTokens,
    required this.cachedTokens,
    required this.cacheWriteTokens,
    required this.costMicroUsd,
    required this.cacheDiscountUsd,
  });

  final int promptTokens;
  final int completionTokens;
  final int? totalTokens;
  final int? cachedTokens;
  final int? cacheWriteTokens;
  final int? costMicroUsd;
  final double? cacheDiscountUsd;
}

/// Shared OpenAI-compatible Chat Completions SSE base driver ([D-403], [D-1304]).
///
/// Centralizes:
/// - `resolveApiKey()` via [ProviderEndpointRegistry] (`EPROVIDER: MISSING_API_KEY` when required)
/// - `buildMessages` / `buildRequestBody`
/// - HTTP cancellation & error mapping via [LlmHttpTransport]
/// - SSE framing, chunked `tool_calls`, and `reasoning_details` normalization via
///   [LlmSseDecoder] and [StreamingChatAccumulator]
/// - `extractUsage` (`prompt_tokens_details`, `cost`, `cache_discount`) and `timings.cache_n` fallback
abstract class OpenAiCompatDriver implements LlmDriver {
  OpenAiCompatDriver({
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

  static const LlmSseDecoder _sseDecoder = LlmSseDecoder();

  final String? explicitBaseUrl;
  final String? explicitApiKey;
  final LlmEnvLoader? envLoader;
  final SecretRedactor redactor;
  final http.Client? _httpClientInit;
  final Duration requestTimeout;

  late final LlmHttpTransport transport = LlmHttpTransport(
    providerDisplayName: providerDisplayName,
    httpClient: _httpClientInit,
    redactor: redactor,
    requestTimeout: requestTimeout,
  );

  /// Underlying HTTP client managed by [transport].
  http.Client get httpClient => transport.httpClient;

  /// Human-readable provider name for error messages (e.g. `OpenRouter`, `OpenAI`).
  String get providerDisplayName;

  /// Primary environment variable name for the API key, used in missing-key hints.
  String? get apiKeyEnvVarName =>
      ProviderEndpointRegistry.specFor(providerId).primaryApiKeyEnvVar;

  /// Whether an API key is required before dispatching requests.
  bool get requiresApiKey => true;

  /// Whether to include `stream_options: {"include_usage": true}` when streaming.
  bool get includeUsageInStream => true;

  /// Error reason emitted for HTTP 401/403 responses.
  String get unauthorizedReason => 'AUTH_FAILED';

  /// Resolves the target `/chat/completions` endpoint URI.
  Uri resolveEndpoint();

  /// Resolves the provider API key via [ProviderEndpointRegistry] ([D-1304]).
  ///
  /// Returns `SyscallResult.failure(EPROVIDER: MISSING_API_KEY)` when [requiresApiKey]
  /// is `true` and no key is configured; returns `SyscallResult.success(null)` when
  /// [requiresApiKey] is `false` (e.g. `openai-compat`).
  SyscallResult<String?> resolveApiKey() {
    final envVar = apiKeyEnvVarName;
    final key = ProviderEndpointRegistry.resolveApiKey(
      providerId,
      explicitApiKey: explicitApiKey,
      envLoader: envLoader,
      redactor: redactor,
      overrideEnvVars: envVar != null ? <String>[envVar] : null,
    );
    if (key == null && requiresApiKey) {
      final envName = envVar ?? 'API_KEY';
      return SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'MISSING_API_KEY',
          message: '$envName is not configured for ${providerId.id}.',
          recoverable: true,
          hint: 'Set $envName in environment or .agent_os/.env.',
        ),
      );
    }
    return SyscallResult<String?>.success(key);
  }

  /// Builds HTTP headers for the Chat Completions request.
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

  /// Converts [ProjectedPrompt.messages] to OpenAI Chat Completions `messages`.
  List<Map<String, dynamic>> buildMessages(LlmChatRequest request) {
    final encodedMessages = <Map<String, dynamic>>[];
    for (final msg in request.prompt.messages) {
      switch (msg.role) {
        case ProjectedRole.system:
          encodedMessages.add(<String, dynamic>{
            'role': 'system',
            'content': msg.content,
          });
        case ProjectedRole.user:
          if (msg.images.isEmpty) {
            encodedMessages.add(<String, dynamic>{
              'role': 'user',
              'content': msg.content,
            });
          } else {
            final parts = <Map<String, dynamic>>[];
            if (msg.content.isNotEmpty) {
              parts.add(<String, dynamic>{
                'type': 'text',
                'text': msg.content,
              });
            }
            for (final img in msg.images) {
              final bytes = request.requireImageBytes(img);
              final b64 = base64Encode(bytes);
              parts.add(<String, dynamic>{
                'type': 'image_url',
                'image_url': <String, dynamic>{
                  'url': 'data:${img.mimeType};base64,$b64',
                },
              });
            }
            encodedMessages.add(<String, dynamic>{
              'role': 'user',
              'content': parts,
            });
          }
        case ProjectedRole.assistant:
          final entry = <String, dynamic>{
            'role': 'assistant',
            'content': msg.content,
          };
          if (msg.toolCalls.isNotEmpty) {
            entry['tool_calls'] = msg.toolCalls
                .map(
                  (tc) => <String, dynamic>{
                    'id': tc.id,
                    'type': 'function',
                    'function': <String, dynamic>{
                      'name': tc.name,
                      'arguments': jsonEncode(tc.arguments),
                    },
                  },
                )
                .toList(growable: false);
          }
          encodedMessages.add(entry);
        case ProjectedRole.tool:
          encodedMessages.add(<String, dynamic>{
            'role': 'tool',
            'tool_call_id': msg.toolCallId ?? '',
            if (msg.toolName != null && msg.toolName!.isNotEmpty)
              'name': msg.toolName,
            'content': msg.content,
          });
      }
    }
    return encodedMessages;
  }

  /// Applies provider-specific reasoning effort fields to [body] ([D-1005]).
  ///
  /// Default implementation emits top-level `reasoning_effort` when
  /// `request.reasoningEffort != null` and leaves [body] unchanged otherwise (`B-01`).
  void applyReasoningEffort(
    Map<String, dynamic> body,
    LlmChatRequest request,
  ) {
    final resolution =
        ReasoningEffortMapper.resolveOpenAiCompat(request.reasoningEffort);
    if (resolution.action == ReasoningEffortWireAction.sendEffort) {
      body['reasoning_effort'] = resolution.wireValue;
    }
  }

  /// Builds the JSON payload for `/chat/completions`.
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final body = <String, dynamic>{
      'model': request.model.modelName,
      'messages': buildMessages(request),
      if (request.prompt.tools.isNotEmpty)
        'tools': request.prompt.tools
            .map((t) => t.toJson())
            .toList(growable: false),
      'stream': request.stream,
      if (request.stream && includeUsageInStream)
        'stream_options': const <String, dynamic>{'include_usage': true},
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.maxTokens != null) 'max_tokens': request.maxTokens,
    };
    applyReasoningEffort(body, request);
    return body;
  }

  /// Constructs `rawReasoningDetails` for [LlmChatResponse] at stream completion.
  Object? buildRawReasoningDetails({
    required List<dynamic> collectedReasoningDetails,
    required Object? singleReasoningDetails,
    required StringBuffer thoughtBuffer,
  }) {
    if (collectedReasoningDetails.isNotEmpty) {
      return List<dynamic>.unmodifiable(collectedReasoningDetails);
    }
    return singleReasoningDetails;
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

    final keyRes = resolveApiKey();
    if (!keyRes.ok) {
      throw LlmDriverException(keyRes.error!);
    }
    final apiKey = keyRes.value;

    final endpoint = resolveEndpoint();
    final endpointStr = endpoint.toString();
    final httpRequest = http.Request('POST', endpoint)
      ..headers.addAll(buildHeaders(request, apiKey: apiKey))
      ..body = jsonEncode(buildRequestBody(request));

    final stopwatch = Stopwatch()..start();
    final response = await transport.send(
      httpRequest,
      cancelToken: cancelToken,
      endpointStr: endpointStr,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final errorBody = await transport.readErrorBody(response);
      throw mapHttpError(
        statusCode: response.statusCode,
        errorBody: errorBody,
        endpointStr: endpointStr,
        hasImageInput: request.hasImageInput,
        preflightVisionCapability: request.preflightVisionCapability,
      );
    }

    if (!request.stream) {
      yield* _parseNonStreamingResponse(
        response.stream,
        stopwatch: stopwatch,
        endpointStr: endpointStr,
      );
      return;
    }

    yield* parseSseStream(
      response.stream,
      stopwatch: stopwatch,
      endpointStr: endpointStr,
      cancelToken: cancelToken,
    );
  }

  /// Parses an OpenAI-compatible SSE byte stream and guarantees [LlmToolCallEvent]
  /// and [LlmDoneEvent] emission on either `data: [DONE]` or HTTP EOF ([D-403], [D-1304]).
  Stream<LlmStreamEvent> parseSseStream(
    Stream<List<int>> byteStream, {
    required Stopwatch stopwatch,
    required String endpointStr,
    CancellationToken? cancelToken,
  }) async* {
    final accumulator = StreamingChatAccumulator(
      stopwatch: stopwatch,
      endpointStr: endpointStr,
    );

    await for (final frame in _sseDecoder.decodeJsonStream(
      byteStream,
      transport: transport,
      cancelToken: cancelToken,
    )) {
      final chunk = frame.json;
      if (chunk['error'] != null) {
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'PROVIDER_ERROR',
            message: redactor.redactString(chunk['error'].toString()),
            recoverable: true,
          ),
        );
      }

      final choices = chunk['choices'];
      if (choices is List && choices.isNotEmpty && choices.first is Map) {
        final choice = Map<String, dynamic>.from(choices.first as Map);
        accumulator.recordFinishReason(choice['finish_reason'] as String?);

        final delta = choice['delta'];
        if (delta is Map) {
          final deltaMap = Map<String, dynamic>.from(delta);
          final thoughtEv = accumulator.appendThought(
            extractReasoningText(deltaMap),
          );
          if (thoughtEv != null) {
            yield thoughtEv;
          }

          accumulator.recordReasoningDetails(deltaMap['reasoning_details']);

          final textEv = accumulator.appendContent(deltaMap['content'] as String?);
          if (textEv != null) {
            yield textEv;
          }

          final rawToolCalls = deltaMap['tool_calls'];
          if (rawToolCalls is List) {
            accumulator.accumulateOpenAiToolCalls(rawToolCalls);
          }
        }
      }

      _applyUsageAndTimings(chunk, accumulator);
    }

    final assembledToolCalls =
        accumulator.finalizeOpenAiToolCalls(redactor: redactor);
    for (final spec in assembledToolCalls) {
      yield LlmToolCallEvent(spec);
    }

    final rawReasoning = buildRawReasoningDetails(
      collectedReasoningDetails: accumulator.reasoningDetails.toList(),
      singleReasoningDetails: accumulator.singleReasoningDetails,
      thoughtBuffer: accumulator.thoughtBuffer,
    );

    yield LlmDoneEvent(
      accumulator.buildResponse(
        toolCalls: assembledToolCalls,
        rawReasoningDetails: rawReasoning,
      ),
    );
  }

  Stream<LlmStreamEvent> _parseNonStreamingResponse(
    Stream<List<int>> byteStream, {
    required Stopwatch stopwatch,
    required String endpointStr,
  }) async* {
    final rawJson =
        await byteStream.transform(const Utf8Decoder(allowMalformed: true)).join();
    final Map<String, dynamic> decoded;
    try {
      final parsed = jsonDecode(rawJson);
      if (parsed is! Map<String, dynamic>) {
        throw const FormatException('Expected JSON object.');
      }
      decoded = parsed;
    } on FormatException catch (e) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_RESPONSE_FORMAT',
          message: redactor.redactString(
            'Invalid JSON response from $providerDisplayName: $e',
          ),
          recoverable: true,
        ),
      );
    }

    if (decoded['error'] != null) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'PROVIDER_ERROR',
          message: redactor.redactString(decoded['error'].toString()),
          recoverable: true,
        ),
      );
    }

    final accumulator = StreamingChatAccumulator(
      stopwatch: stopwatch,
      endpointStr: endpointStr,
      initialTtftMs: stopwatch.elapsedMilliseconds,
    );

    final choices = decoded['choices'];
    if (choices is List && choices.isNotEmpty && choices.first is Map) {
      final choice = Map<String, dynamic>.from(choices.first as Map);
      accumulator.recordFinishReason(choice['finish_reason'] as String?);
      final message = choice['message'];
      if (message is Map) {
        final msgMap = Map<String, dynamic>.from(message);
        final thoughtEv = accumulator.appendThought(
          extractReasoningText(msgMap),
        );
        if (thoughtEv != null) {
          yield thoughtEv;
        }
        if (msgMap['reasoning_details'] != null) {
          accumulator.singleReasoningDetails = msgMap['reasoning_details'];
        }
        final textEv = accumulator.appendContent(msgMap['content'] as String?);
        if (textEv != null) {
          yield textEv;
        }
        final rawToolCalls = msgMap['tool_calls'];
        if (rawToolCalls is List) {
          accumulator.accumulateOpenAiToolCalls(rawToolCalls);
        }
      }
    }

    _applyUsageAndTimings(decoded, accumulator);

    final assembledToolCalls =
        accumulator.finalizeOpenAiToolCalls(redactor: redactor);
    for (final spec in assembledToolCalls) {
      yield LlmToolCallEvent(spec);
    }

    final rawReasoning = buildRawReasoningDetails(
      collectedReasoningDetails: const <dynamic>[],
      singleReasoningDetails: accumulator.singleReasoningDetails,
      thoughtBuffer: accumulator.thoughtBuffer,
    );

    yield LlmDoneEvent(
      accumulator.buildResponse(
        toolCalls: assembledToolCalls,
        rawReasoningDetails: rawReasoning,
      ),
    );
  }

  void _applyUsageAndTimings(
    Map<String, dynamic> payload,
    StreamingChatAccumulator accumulator,
  ) {
    final usage = payload['usage'];
    if (usage is Map) {
      final parsedUsage = extractUsage(Map<String, dynamic>.from(usage));
      accumulator.recordUsage(
        promptTokens: parsedUsage.promptTokens,
        completionTokens: parsedUsage.completionTokens,
        totalTokens: parsedUsage.totalTokens,
        cachedTokens: parsedUsage.cachedTokens,
        cacheWriteTokens: parsedUsage.cacheWriteTokens,
        costMicroUsd: parsedUsage.costMicroUsd,
        cacheDiscountUsd: parsedUsage.cacheDiscountUsd,
      );
    }
    final timings = payload['timings'];
    if (timings is Map) {
      accumulator.applyCacheNFallback((timings['cache_n'] as num?)?.toInt());
    }
  }

  /// Maps non-2xx HTTP responses to structured [LlmDriverException] with secret redaction ([D-403], [D-1712]).
  LlmDriverException mapHttpError({
    required int statusCode,
    required String errorBody,
    required String endpointStr,
    bool hasImageInput = false,
    VisionCapability preflightVisionCapability = VisionCapability.unknown,
  }) {
    return transport.mapHttpError(
      statusCode: statusCode,
      errorBody: errorBody,
      endpointStr: endpointStr,
      unauthorizedReason: unauthorizedReason,
      hasImageInput: hasImageInput,
      preflightVisionCapability: preflightVisionCapability,
    );
  }

  /// Normalizes and merges chunked SSE `delta.reasoning_details` lists ([D-604]).
  static List<dynamic> mergeReasoningDetailsChunks(
    List<List<dynamic>> chunks,
  ) {
    return ReasoningDetailsAccumulator.mergeChunks(chunks);
  }

  /// Extracts reasoning text from `reasoning_content`, `reasoning`, or `reasoning_details`.
  static String? extractReasoningText(Map<String, dynamic> map) {
    final reasoningContent = map['reasoning_content'];
    if (reasoningContent is String && reasoningContent.isNotEmpty) {
      return reasoningContent;
    }
    final reasoning = map['reasoning'];
    if (reasoning is String && reasoning.isNotEmpty) {
      return reasoning;
    }
    final Object? details = map['reasoning_details'];
    if (details != null) {
      final extracted = _extractTextFromReasoningDetails(details);
      if (extracted != null && extracted.isNotEmpty) {
        return extracted;
      }
    }
    return null;
  }

  static String? _extractTextFromReasoningDetails(Object details) {
    if (details is String) {
      return details.isEmpty ? null : details;
    }
    if (details is Map) {
      for (final key
          in const <String>['text', 'thinking', 'reasoning', 'summary']) {
        final val = details[key];
        if (val is String && val.isNotEmpty) {
          return val;
        }
      }
      return null;
    }
    if (details is List) {
      final buf = StringBuffer();
      for (final Object? item in details) {
        if (item == null) continue;
        final part = _extractTextFromReasoningDetails(item);
        if (part != null && part.isNotEmpty) {
          buf.write(part);
        }
      }
      return buf.isEmpty ? null : buf.toString();
    }
    return null;
  }

  /// Extracts token, cache, and cost fields from an OpenAI-compatible `usage` map.
  static ParsedOpenAiUsage extractUsage(Map<String, dynamic> usage) {
    final promptTokens = (usage['prompt_tokens'] as num?)?.toInt() ?? 0;
    final completionTokens = (usage['completion_tokens'] as num?)?.toInt() ?? 0;
    final totalTokens = (usage['total_tokens'] as num?)?.toInt();

    final details = usage['prompt_tokens_details'];
    int? cachedTokens;
    int? cacheWriteTokens;
    if (details is Map) {
      cachedTokens = (details['cached_tokens'] as num?)?.toInt();
      cacheWriteTokens = (details['cache_write_tokens'] as num?)?.toInt();
    }

    final rawCost = usage['cost'];
    final int? costMicroUsd =
        rawCost is num ? (rawCost.toDouble() * 1000000).round() : null;
    final rawDiscount = usage['cache_discount'];
    final double? cacheDiscountUsd =
        rawDiscount is num ? rawDiscount.toDouble() : null;

    return ParsedOpenAiUsage(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: totalTokens,
      cachedTokens: cachedTokens,
      cacheWriteTokens: cacheWriteTokens,
      costMicroUsd: costMicroUsd,
      cacheDiscountUsd: cacheDiscountUsd,
    );
  }

  /// Releases the internal HTTP client if owned by this driver.
  void close() {
    transport.close();
  }
}
