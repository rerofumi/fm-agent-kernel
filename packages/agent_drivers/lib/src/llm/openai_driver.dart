import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_env_loader.dart';
import 'llm_http_transport.dart';
import 'llm_sse_decoder.dart';
import 'open_ai_compat_driver.dart';
import 'provider_endpoint_registry.dart';
import 'reasoning_effort_mapper.dart';

/// OpenAI `/v1/responses` SSE streaming driver ([D-402], [D-403], [D-605], [D-1304]).
///
/// Uses the OpenAI Responses API so newer reasoning models (e.g. `gpt-5*`,
/// `gpt-6*`, `o1`, `o3`, `o4`) can combine active reasoning with function
/// tools seamlessly alongside standard models (`gpt-4o`, `gpt-4.1`, etc.).
///
/// Implements:
/// - `OPENAI_API_KEY` Bearer authentication via [ProviderEndpointRegistry]
/// - Stateless requests (`store: false`) with Segment 0 `instructions` and
///   flat `tools` (`strict: false`)
/// - `prompt_cache_key` injection from non-empty `sessionUuid`
/// - `include: ["reasoning.encrypted_content"]` and `temperature` omission for
///   reasoning models (`o1`, `o3`, `o4`, `gpt-5+` families)
/// - Verbatim same-model replay of `response.output` items (including
///   `reasoning` with `encrypted_content`) via `rawReasoningDetails`, with
///   `call_id` alignment across [CanonicalIrProjector] normalized tool IDs
/// - `usage.input_tokens_details.cached_tokens` extraction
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
  static const String reasoningDetailsFormat = 'openai-responses-v1';

  static const LlmSseDecoder _sseDecoder = LlmSseDecoder();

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
    return request.prompt.tools
        .map(
          (t) => <String, dynamic>{
            'type': 'function',
            'name': t.name,
            'description': t.description,
            'parameters': t.parametersJsonSchema,
            'strict': false,
          },
        )
        .toList(growable: false);
  }

  /// Builds the OpenAI `/v1/responses` JSON payload ([D-402], [D-403], [D-605]).
  Map<String, dynamic> buildRequestBody(
    LlmChatRequest request, {
    bool stripReasoningReplay = false,
  }) {
    final instructionParts = <String>[];
    final inputItems = <Map<String, dynamic>>[];
    final callIdAliasMap = <String, String>{};
    var seenNonSystem = false;

    for (final msg in request.prompt.messages) {
      switch (msg.role) {
        case ProjectedRole.system:
          if (!seenNonSystem) {
            if (msg.content.isNotEmpty) {
              instructionParts.add(msg.content);
            }
          } else {
            inputItems.add(<String, dynamic>{
              'type': 'message',
              'role': 'developer',
              'content': msg.content,
            });
          }
        case ProjectedRole.user:
          seenNonSystem = true;
          if (msg.images.isEmpty) {
            inputItems.add(<String, dynamic>{
              'type': 'message',
              'role': 'user',
              'content': msg.content,
            });
          } else {
            final parts = <Map<String, dynamic>>[];
            if (msg.content.isNotEmpty) {
              parts.add(<String, dynamic>{
                'type': 'input_text',
                'text': msg.content,
              });
            }
            for (final img in msg.images) {
              final bytes = request.requireImageBytes(img);
              final b64 = base64Encode(bytes);
              parts.add(<String, dynamic>{
                'type': 'input_image',
                'image_url': 'data:${img.mimeType};base64,$b64',
                'detail': 'high',
              });
            }
            inputItems.add(<String, dynamic>{
              'type': 'message',
              'role': 'user',
              'content': parts,
            });
          }
        case ProjectedRole.assistant:
          seenNonSystem = true;
          final replayed = stripReasoningReplay
              ? null
              : _extractReplayableOutputItems(
                  msg.rawReasoningDetails,
                );
          if (replayed != null && replayed.isNotEmpty) {
            var fcIdx = 0;
            for (final item in replayed) {
              if (item['type'] == 'function_call') {
                final origCallId = item['call_id'];
                if (origCallId is String &&
                    origCallId.isNotEmpty &&
                    fcIdx < msg.toolCalls.length) {
                  callIdAliasMap[msg.toolCalls[fcIdx].id] = origCallId;
                }
                fcIdx++;
              }
              inputItems.add(item);
            }
          } else {
            if (msg.content.isNotEmpty) {
              inputItems.add(<String, dynamic>{
                'type': 'message',
                'role': 'assistant',
                'content': msg.content,
              });
            }
            for (final tc in msg.toolCalls) {
              callIdAliasMap[tc.id] = tc.id;
              inputItems.add(<String, dynamic>{
                'type': 'function_call',
                'call_id': tc.id,
                'name': tc.name,
                'arguments': jsonEncode(tc.arguments),
              });
            }
          }
        case ProjectedRole.tool:
          seenNonSystem = true;
          final rawId = msg.toolCallId ?? '';
          final wireCallId = callIdAliasMap[rawId] ?? rawId;
          inputItems.add(<String, dynamic>{
            'type': 'function_call_output',
            'call_id': wireCallId,
            'output': msg.content,
          });
      }
    }

    final reasoningModel = isReasoningModel(request.model.modelName);
    final effortResolution = ReasoningEffortMapper.resolveOpenAi(
      request.model.modelName,
      request.reasoningEffort,
    );
    final isReasoningDisabled =
        effortResolution.action == ReasoningEffortWireAction.sendEffort &&
            effortResolution.wireValue == 'none';
    final tools = buildTools(request);
    final instructions = instructionParts.join('\n\n');

    return <String, dynamic>{
      'model': request.model.modelName,
      if (instructions.isNotEmpty) 'instructions': instructions,
      'input': inputItems,
      if (tools.isNotEmpty) 'tools': tools,
      'store': false,
      'stream': request.stream,
      if (request.sessionUuid.trim().isNotEmpty)
        'prompt_cache_key': request.sessionUuid,
      if (request.maxTokens != null) 'max_output_tokens': request.maxTokens,
      if (!reasoningModel && request.temperature != null)
        'temperature': request.temperature,
      if (reasoningModel && !isReasoningDisabled)
        'include': const <String>['reasoning.encrypted_content'],
      if (effortResolution.action == ReasoningEffortWireAction.sendEffort)
        'reasoning': <String, dynamic>{
          'effort': effortResolution.wireValue,
        },
    };
  }

  /// Extracts token and cache fields from an OpenAI Responses API `usage` map.
  static ParsedOpenAiUsage extractUsage(Map<String, dynamic> usage) {
    final promptTokens = (usage['input_tokens'] as num?)?.toInt() ??
        (usage['prompt_tokens'] as num?)?.toInt() ??
        0;
    final completionTokens = (usage['output_tokens'] as num?)?.toInt() ??
        (usage['completion_tokens'] as num?)?.toInt() ??
        0;
    final totalTokens = (usage['total_tokens'] as num?)?.toInt();

    final details =
        usage['input_tokens_details'] ?? usage['prompt_tokens_details'];
    int? cachedTokens;
    int? cacheWriteTokens;
    if (details is Map) {
      cachedTokens = (details['cached_tokens'] as num?)?.toInt();
      cacheWriteTokens = (details['cache_write_tokens'] as num?)?.toInt();
    }

    return ParsedOpenAiUsage(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: totalTokens,
      cachedTokens: cachedTokens,
      cacheWriteTokens: cacheWriteTokens,
      costMicroUsd: null,
      cacheDiscountUsd: null,
    );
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
    final hasReplayedReasoning = _hasReplayedReasoningItem(initialBody);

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
      yield* _parseNonStreamingResponse(
        response.stream,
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
  }) async* {
    final accumulator = StreamingChatAccumulator(
      stopwatch: stopwatch,
      endpointStr: endpointStr,
    );
    final pendingToolCalls = <int, _PendingResponseToolCall>{};
    final itemIdToOutputIndex = <String, int>{};
    final completedOutputItems = <int, Map<String, dynamic>>{};
    List<Map<String, dynamic>>? terminalOutputItems;

    var completed = false;
    var fallbackToolIndex = 0;

    _PendingResponseToolCall resolvePendingTool({
      int? outputIndex,
      String? itemId,
    }) {
      int? key;
      if (itemId != null && itemId.isNotEmpty) {
        key = itemIdToOutputIndex[itemId];
      }
      if (key == null) {
        if (outputIndex != null) {
          key = outputIndex;
        } else {
          while (pendingToolCalls.containsKey(fallbackToolIndex)) {
            fallbackToolIndex++;
          }
          key = fallbackToolIndex++;
        }
      }
      final pending =
          pendingToolCalls.putIfAbsent(key, _PendingResponseToolCall.new);
      if (itemId != null && itemId.isNotEmpty) {
        pending.itemId = itemId;
        itemIdToOutputIndex[itemId] = key;
      }
      return pending;
    }

    await for (final frame in _sseDecoder.decodeJsonStream(
      byteStream,
      transport: _transport,
      cancelToken: cancelToken,
    )) {
      final chunk = frame.json;
      final eventType = chunk['type'] as String?;
      if (eventType == 'error' || chunk['error'] != null) {
        final errDetail = chunk['error'] ?? chunk;
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'PROVIDER_ERROR',
            message: redactor.redactString(errDetail.toString()),
            recoverable: true,
          ),
        );
      }

      if (eventType == 'response.failed') {
        final respMap = chunk['response'];
        final errDetail = (respMap is Map && respMap['error'] != null)
            ? respMap['error']
            : chunk;
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'PROVIDER_ERROR',
            message: redactor.redactString(errDetail.toString()),
            recoverable: true,
          ),
        );
      }

      switch (eventType) {
        case 'response.output_text.delta':
          final textEv = accumulator.appendContent(chunk['delta'] as String?);
          if (textEv != null) {
            yield textEv;
          }

        case 'response.reasoning_summary_text.delta':
        case 'response.reasoning_text.delta':
        case 'response.reasoning.delta':
          final thoughtEv = accumulator.appendThought(chunk['delta'] as String?);
          if (thoughtEv != null) {
            yield thoughtEv;
          }

        case 'response.output_item.added':
          final outputIndex = (chunk['output_index'] as num?)?.toInt();
          final rawItem = chunk['item'];
          if (rawItem is Map && rawItem['type'] == 'function_call') {
            final item = _deepCopyJsonMap(rawItem);
            final pending = resolvePendingTool(
              outputIndex: outputIndex,
              itemId: item['id'] as String?,
            );
            final callId = item['call_id'];
            if (callId is String && callId.isNotEmpty) {
              pending.callId = callId;
            }
            final name = item['name'];
            if (name is String && name.isNotEmpty) {
              pending.name = name;
            }
            final args = item['arguments'];
            if (args is String && args.isNotEmpty) {
              pending.argumentsBuffer
                ..clear()
                ..write(args);
            }
          }

        case 'response.function_call_arguments.delta':
          final delta = chunk['delta'];
          if (delta is String && delta.isNotEmpty) {
            accumulator.markFirstToken();
            final pending = resolvePendingTool(
              outputIndex: (chunk['output_index'] as num?)?.toInt(),
              itemId: chunk['item_id'] as String?,
            );
            pending.argumentsBuffer.write(delta);
          }

        case 'response.function_call_arguments.done':
          final pending = resolvePendingTool(
            outputIndex: (chunk['output_index'] as num?)?.toInt(),
            itemId: chunk['item_id'] as String?,
          );
          final name = chunk['name'];
          if (name is String && name.isNotEmpty) {
            pending.name = name;
          }
          final args = chunk['arguments'];
          if (args is String) {
            pending.argumentsBuffer
              ..clear()
              ..write(args);
          }

        case 'response.output_item.done':
          final outputIndex = (chunk['output_index'] as num?)?.toInt();
          final rawItem = chunk['item'];
          if (rawItem is Map) {
            final item = _deepCopyJsonMap(rawItem);
            completedOutputItems[outputIndex ?? completedOutputItems.length] =
                item;
            if (item['type'] == 'function_call') {
              final pending = resolvePendingTool(
                outputIndex: outputIndex,
                itemId: item['id'] as String?,
              );
              final callId = item['call_id'];
              if (callId is String && callId.isNotEmpty) {
                pending.callId = callId;
              }
              final name = item['name'];
              if (name is String && name.isNotEmpty) {
                pending.name = name;
              }
              final args = item['arguments'];
              if (args is String) {
                pending.argumentsBuffer
                  ..clear()
                  ..write(args);
              }
            }
          }

        case 'response.completed':
        case 'response.incomplete':
          final rawResp = chunk['response'];
          if (rawResp is Map) {
            final respMap = _deepCopyJsonMap(rawResp);
            final usage = respMap['usage'];
            if (usage is Map) {
              final parsed = extractUsage(_deepCopyJsonMap(usage));
              accumulator.recordUsage(
                promptTokens: parsed.promptTokens,
                completionTokens: parsed.completionTokens,
                totalTokens: parsed.totalTokens,
                cachedTokens: parsed.cachedTokens,
                cacheWriteTokens: parsed.cacheWriteTokens,
              );
            }

            final rawOutput = respMap['output'];
            if (rawOutput is List && rawOutput.isNotEmpty) {
              terminalOutputItems = rawOutput
                  .whereType<Map<dynamic, dynamic>>()
                  .map(_deepCopyJsonMap)
                  .toList(growable: false);
            }

            if (eventType == 'response.incomplete') {
              accumulator.recordFinishReason(
                _mapIncompleteReason(respMap['incomplete_details']),
              );
            }
          }

          if (terminalOutputItems != null) {
            for (final ev in _hydrateMissingFromOutput(
              outputItems: terminalOutputItems,
              accumulator: accumulator,
              pendingToolCalls: pendingToolCalls,
              resolvePendingTool: resolvePendingTool,
            )) {
              yield ev;
            }
          }

          if (!completed) {
            completed = true;
            final assembledToolCalls = _finalizeToolCalls(pendingToolCalls);
            for (final spec in assembledToolCalls) {
              yield LlmToolCallEvent(spec);
            }
            final effectiveOutput = terminalOutputItems ??
                _sortedOutputItems(completedOutputItems);
            yield LlmDoneEvent(
              accumulator.buildResponse(
                toolCalls: assembledToolCalls,
                rawReasoningDetails: _buildRawReasoningDetails(effectiveOutput),
              ),
            );
          }
      }
    }

    if (!completed) {
      completed = true;
      final effectiveOutput =
          terminalOutputItems ?? _sortedOutputItems(completedOutputItems);
      if (effectiveOutput.isNotEmpty) {
        for (final ev in _hydrateMissingFromOutput(
          outputItems: effectiveOutput,
          accumulator: accumulator,
          pendingToolCalls: pendingToolCalls,
          resolvePendingTool: resolvePendingTool,
        )) {
          yield ev;
        }
      }

      final assembledToolCalls = _finalizeToolCalls(pendingToolCalls);
      for (final spec in assembledToolCalls) {
        yield LlmToolCallEvent(spec);
      }

      yield LlmDoneEvent(
        accumulator.buildResponse(
          toolCalls: assembledToolCalls,
          rawReasoningDetails: _buildRawReasoningDetails(effectiveOutput),
        ),
      );
    }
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

    if (decoded['error'] != null || decoded['status'] == 'failed') {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'PROVIDER_ERROR',
          message: redactor.redactString(
            (decoded['error'] ?? decoded).toString(),
          ),
          recoverable: true,
        ),
      );
    }

    final accumulator = StreamingChatAccumulator(
      stopwatch: stopwatch,
      endpointStr: endpointStr,
      initialTtftMs: stopwatch.elapsedMilliseconds,
    );
    final pendingToolCalls = <int, _PendingResponseToolCall>{};

    final rawOutput = decoded['output'];
    final outputItems = rawOutput is List
        ? rawOutput
            .whereType<Map<dynamic, dynamic>>()
            .map(_deepCopyJsonMap)
            .toList(growable: false)
        : const <Map<String, dynamic>>[];

    var idx = 0;
    for (final ev in _hydrateMissingFromOutput(
      outputItems: outputItems,
      accumulator: accumulator,
      pendingToolCalls: pendingToolCalls,
      resolvePendingTool: ({int? outputIndex, String? itemId}) {
        final key = outputIndex ?? idx++;
        final pending =
            pendingToolCalls.putIfAbsent(key, _PendingResponseToolCall.new);
        if (itemId != null && itemId.isNotEmpty) {
          pending.itemId = itemId;
        }
        return pending;
      },
    )) {
      yield ev;
    }

    final usage = decoded['usage'];
    if (usage is Map) {
      final parsed = extractUsage(_deepCopyJsonMap(usage));
      accumulator.recordUsage(
        promptTokens: parsed.promptTokens,
        completionTokens: parsed.completionTokens,
        totalTokens: parsed.totalTokens,
        cachedTokens: parsed.cachedTokens,
        cacheWriteTokens: parsed.cacheWriteTokens,
      );
    }

    final assembledToolCalls = _finalizeToolCalls(pendingToolCalls);
    for (final spec in assembledToolCalls) {
      yield LlmToolCallEvent(spec);
    }

    final status = decoded['status'];
    if (status == 'incomplete') {
      accumulator.recordFinishReason(
        _mapIncompleteReason(decoded['incomplete_details']),
      );
    }

    yield LlmDoneEvent(
      accumulator.buildResponse(
        toolCalls: assembledToolCalls,
        rawReasoningDetails: _buildRawReasoningDetails(outputItems),
      ),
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

  static bool _hasReplayedReasoningItem(Map<String, dynamic> requestBody) {
    final input = requestBody['input'];
    if (input is! List) {
      return false;
    }
    for (final item in input) {
      if (item is Map && item['type'] == 'reasoning') {
        return true;
      }
    }
    return false;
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

  static List<Map<String, dynamic>>? _extractReplayableOutputItems(
    Object? rawReasoningDetails,
  ) {
    if (rawReasoningDetails is! Map) {
      return null;
    }
    if (rawReasoningDetails['format'] != reasoningDetailsFormat) {
      return null;
    }
    final rawOutput = rawReasoningDetails['output'];
    if (rawOutput is! List || rawOutput.isEmpty) {
      return null;
    }
    final items = <Map<String, dynamic>>[];
    for (final rawItem in rawOutput) {
      if (rawItem is! Map) {
        continue;
      }
      final copy = _deepCopyJsonMap(rawItem);
      if (copy['type'] == 'reasoning') {
        final enc = copy['encrypted_content'];
        if (enc is! String ||
            enc.isEmpty ||
            enc.contains(SecretRedactor.redactedToken)) {
          continue;
        }
      }
      items.add(copy);
    }
    return items.isEmpty ? null : items;
  }

  static Object? _buildRawReasoningDetails(
    List<Map<String, dynamic>> outputItems,
  ) {
    if (outputItems.isEmpty) {
      return null;
    }
    var hasEncryptedReasoning = false;
    final replayable = <Map<String, dynamic>>[];
    for (final item in outputItems) {
      if (item['type'] == 'reasoning') {
        final enc = item['encrypted_content'];
        if (enc is String && enc.isNotEmpty) {
          hasEncryptedReasoning = true;
          replayable.add(_deepCopyJsonMap(item));
        }
        continue;
      }
      replayable.add(_deepCopyJsonMap(item));
    }
    if (!hasEncryptedReasoning || replayable.isEmpty) {
      return null;
    }
    return <String, dynamic>{
      'format': reasoningDetailsFormat,
      'output': List<Map<String, dynamic>>.unmodifiable(replayable),
    };
  }

  static List<Map<String, dynamic>> _sortedOutputItems(
    Map<int, Map<String, dynamic>> completedOutputItems,
  ) {
    if (completedOutputItems.isEmpty) {
      return const <Map<String, dynamic>>[];
    }
    final keys = completedOutputItems.keys.toList()..sort();
    return keys
        .map((k) => completedOutputItems[k]!)
        .toList(growable: false);
  }

  static List<LlmStreamEvent> _hydrateMissingFromOutput({
    required List<Map<String, dynamic>> outputItems,
    required StreamingChatAccumulator accumulator,
    required Map<int, _PendingResponseToolCall> pendingToolCalls,
    required _PendingResponseToolCall Function({
      int? outputIndex,
      String? itemId,
    }) resolvePendingTool,
  }) {
    final emitted = <LlmStreamEvent>[];
    final needsText = accumulator.contentBuffer.isEmpty;
    final needsThought = accumulator.thoughtBuffer.isEmpty;
    final needsTools = pendingToolCalls.isEmpty;

    for (var i = 0; i < outputItems.length; i++) {
      final item = outputItems[i];
      final type = item['type'];
      if (type == 'reasoning' && needsThought) {
        final summary = item['summary'];
        if (summary is List) {
          for (final part in summary) {
            if (part is Map) {
              final thoughtEv = accumulator.appendThought(
                part['text'] as String?,
              );
              if (thoughtEv != null) {
                emitted.add(thoughtEv);
              }
            }
          }
        }
      } else if (type == 'message' && needsText) {
        final content = item['content'];
        if (content is String) {
          final textEv = accumulator.appendContent(content);
          if (textEv != null) {
            emitted.add(textEv);
          }
        } else if (content is List) {
          for (final part in content) {
            if (part is Map) {
              final textEv = accumulator.appendContent(part['text'] as String?);
              if (textEv != null) {
                emitted.add(textEv);
              }
            }
          }
        }
      } else if (type == 'function_call' && needsTools) {
        final pending = resolvePendingTool(
          outputIndex: i,
          itemId: item['id'] as String?,
        );
        final callId = item['call_id'];
        if (callId is String && callId.isNotEmpty) {
          pending.callId = callId;
        }
        final name = item['name'];
        if (name is String && name.isNotEmpty) {
          pending.name = name;
        }
        final args = item['arguments'];
        if (args is String) {
          pending.argumentsBuffer
            ..clear()
            ..write(args);
        } else if (args is Map) {
          pending.argumentsBuffer
            ..clear()
            ..write(jsonEncode(args));
        }
      }
    }
    return emitted;
  }

  static String _mapIncompleteReason(Object? incompleteDetails) {
    if (incompleteDetails is Map) {
      final reason = incompleteDetails['reason'];
      if (reason == 'max_output_tokens') {
        return 'length';
      }
      if (reason == 'content_filter') {
        return 'content_filter';
      }
      if (reason is String && reason.isNotEmpty) {
        return reason;
      }
    }
    return 'incomplete';
  }

  List<LlmToolCallSpec> _finalizeToolCalls(
    Map<int, _PendingResponseToolCall> pendingToolCalls,
  ) {
    if (pendingToolCalls.isEmpty) {
      return const <LlmToolCallSpec>[];
    }
    final sortedKeys = pendingToolCalls.keys.toList()..sort();
    final specs = <LlmToolCallSpec>[];
    for (final idx in sortedKeys) {
      final pending = pendingToolCalls[idx]!;
      final rawArgs = pending.argumentsBuffer.toString().trim();
      Map<String, dynamic> parsedArgs = const <String, dynamic>{};
      if (rawArgs.isNotEmpty) {
        try {
          final decoded = jsonDecode(rawArgs);
          if (decoded is! Map) {
            throw const FormatException('Tool arguments JSON must be an object.');
          }
          parsedArgs = Map<String, dynamic>.from(decoded);
        } on FormatException catch (e) {
          throw LlmDriverException(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'INVALID_TOOL_ARGUMENTS',
              message: redactor.redactString(
                'Invalid tool call JSON arguments for "${pending.name}": $e',
              ),
              recoverable: true,
            ),
          );
        }
      }
      final id = (pending.callId != null && pending.callId!.isNotEmpty)
          ? pending.callId!
          : (pending.itemId != null && pending.itemId!.isNotEmpty)
              ? pending.itemId!
              : 'call_${specs.length + 1}';
      specs.add(
        LlmToolCallSpec(
          id: id,
          name: pending.name,
          arguments: parsedArgs,
        ),
      );
    }
    return specs;
  }

  static Map<String, dynamic> _deepCopyJsonMap(Map<dynamic, dynamic> source) {
    return <String, dynamic>{
      for (final entry in source.entries)
        entry.key.toString(): _deepCopyJsonValue(entry.value),
    };
  }

  static dynamic _deepCopyJsonValue(Object? value) {
    if (value is Map) {
      return _deepCopyJsonMap(value);
    }
    if (value is List) {
      return value.map<dynamic>(_deepCopyJsonValue).toList(growable: false);
    }
    return value;
  }
}

class _PendingResponseToolCall {
  String? itemId;
  String? callId;
  String name = '';
  final StringBuffer argumentsBuffer = StringBuffer();
}
