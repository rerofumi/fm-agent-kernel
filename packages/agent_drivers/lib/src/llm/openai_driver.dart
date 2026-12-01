import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_env_loader.dart';
import 'open_ai_compat_driver.dart';
import 'reasoning_effort_mapper.dart';

/// OpenAI `/v1/responses` SSE streaming driver ([D-402], [D-403], [D-605]).
///
/// Uses the OpenAI Responses API so newer reasoning models (e.g. `gpt-5*`,
/// `gpt-6*`, `o1`, `o3`, `o4`) can combine active reasoning with function
/// tools seamlessly alongside standard models (`gpt-4o`, `gpt-4.1`, etc.).
///
/// Implements:
/// - `OPENAI_API_KEY` Bearer authentication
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
        httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null {
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      this.redactor.registerSecret(apiKey);
    }
  }

  static const String defaultBaseUrl = 'https://api.openai.com/v1';

  /// Format tag stored inside `rawReasoningDetails` for stateless Responses API
  /// output replay.
  static const String reasoningDetailsFormat = 'openai-responses-v1';

  final String? explicitBaseUrl;
  final String? explicitApiKey;
  final LlmEnvLoader? envLoader;
  final SecretRedactor redactor;
  final http.Client httpClient;
  final bool _ownsClient;
  final Duration requestTimeout;

  /// Returns `true` when [modelName] belongs to an OpenAI reasoning model family
  /// (`o1`, `o3`, `o4`, `gpt-5`, `gpt-6`, etc., case-insensitive).
  static bool isReasoningModel(String modelName) {
    return ReasoningEffortMapper.isOpenAiReasoningModel(modelName);
  }

  @override
  LlmProviderId get providerId => LlmProviderId.openai;

  String get providerDisplayName => 'OpenAI';

  String get apiKeyEnvVarName => 'OPENAI_API_KEY';

  /// Resolves the target OpenAI `/v1/responses` endpoint URI.
  Uri resolveEndpoint() {
    var raw = (explicitBaseUrl != null && explicitBaseUrl!.trim().isNotEmpty)
        ? explicitBaseUrl!.trim()
        : ((envLoader != null
                ? envLoader!.get('OPENAI_BASE_URL')
                : Platform.environment['OPENAI_BASE_URL']) ??
            defaultBaseUrl);

    if (raw.isEmpty) {
      raw = defaultBaseUrl;
    }
    final uri = Uri.parse(raw);
    var path = uri.path;
    while (path.endsWith('/')) {
      path = path.substring(0, path.length - 1);
    }
    if (path.endsWith('/responses')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/chat/completions')) {
      final prefix =
          path.substring(0, path.length - '/chat/completions'.length);
      return uri.replace(path: '$prefix/responses');
    }
    if (path.endsWith('/v1')) {
      return uri.replace(path: '$path/responses');
    }
    return uri.replace(path: '$path/v1/responses');
  }

  /// Resolves the OpenAI API key, or returns `null` if unconfigured.
  String? resolveApiKey() {
    if (explicitApiKey != null && explicitApiKey!.trim().isNotEmpty) {
      final key = explicitApiKey!.trim();
      redactor.registerSecret(key);
      return key;
    }
    final fromEnv = envLoader != null
        ? envLoader!.get('OPENAI_API_KEY')
        : Platform.environment['OPENAI_API_KEY'];
    if (fromEnv != null && fromEnv.trim().isNotEmpty) {
      final key = fromEnv.trim();
      redactor.registerSecret(key);
      return key;
    }
    return null;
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
          inputItems.add(<String, dynamic>{
            'type': 'message',
            'role': 'user',
            'content': msg.content,
          });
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
      var errorBody = await _readErrorBody(response);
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
          errorBody = await _readErrorBody(response);
          throw mapHttpError(
            statusCode: response.statusCode,
            errorBody: errorBody,
            endpointStr: endpointStr,
          );
        }
      } else {
        throw mapHttpError(
          statusCode: response.statusCode,
          errorBody: errorBody,
          endpointStr: endpointStr,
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
  /// [LlmToolCallEvent] and [LlmDoneEvent] emission on terminal event or EOF.
  Stream<LlmStreamEvent> parseResponsesSseStream(
    Stream<List<int>> byteStream, {
    required Stopwatch stopwatch,
    required String endpointStr,
    CancellationToken? cancelToken,
  }) async* {
    final contentBuffer = StringBuffer();
    final thoughtBuffer = StringBuffer();
    final pendingToolCalls = <int, _PendingResponseToolCall>{};
    final itemIdToOutputIndex = <String, int>{};
    final completedOutputItems = <int, Map<String, dynamic>>{};
    List<Map<String, dynamic>>? terminalOutputItems;

    int? ttftMs;
    var promptTokens = 0;
    var completionTokens = 0;
    int? totalTokens;
    int? cachedTokens;
    int? cacheWriteTokens;
    String? finishReason;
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

    final lineStream =
        byteStream.transform(utf8.decoder).transform(const LineSplitter());

    await for (final rawLine in _withStreamCancellation(lineStream, cancelToken)) {
      final line = rawLine.trim();
      if (line.isEmpty || line.startsWith(':') || line.startsWith('event:')) {
        continue;
      }
      if (!line.startsWith('data:')) {
        continue;
      }
      final payload = line.substring('data:'.length).trim();
      if (payload == '[DONE]') {
        break;
      }

      final Map<String, dynamic> chunk;
      try {
        final decoded = jsonDecode(payload);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Expected JSON object SSE payload.');
        }
        chunk = decoded;
      } on FormatException catch (e) {
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_RESPONSE_FORMAT',
            message: redactor.redactString(
              'Invalid SSE JSON chunk from $providerDisplayName: $e',
            ),
            recoverable: true,
          ),
        );
      }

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
          final delta = chunk['delta'];
          if (delta is String && delta.isNotEmpty) {
            ttftMs ??= stopwatch.elapsedMilliseconds;
            contentBuffer.write(delta);
            yield LlmTextDelta(delta);
          }

        case 'response.reasoning_summary_text.delta':
        case 'response.reasoning_text.delta':
        case 'response.reasoning.delta':
          final delta = chunk['delta'];
          if (delta is String && delta.isNotEmpty) {
            ttftMs ??= stopwatch.elapsedMilliseconds;
            thoughtBuffer.write(delta);
            yield LlmThoughtDelta(delta);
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
            ttftMs ??= stopwatch.elapsedMilliseconds;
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
              promptTokens = parsed.promptTokens;
              completionTokens = parsed.completionTokens;
              totalTokens = parsed.totalTokens;
              cachedTokens = parsed.cachedTokens;
              cacheWriteTokens = parsed.cacheWriteTokens;
            }

            final rawOutput = respMap['output'];
            if (rawOutput is List && rawOutput.isNotEmpty) {
              terminalOutputItems = rawOutput
                  .whereType<Map<dynamic, dynamic>>()
                  .map(_deepCopyJsonMap)
                  .toList(growable: false);
            }

            if (eventType == 'response.incomplete') {
              finishReason = _mapIncompleteReason(respMap['incomplete_details']);
            }
          }

          if (terminalOutputItems != null) {
            for (final ev in _hydrateMissingFromOutput(
              outputItems: terminalOutputItems,
              contentBuffer: contentBuffer,
              thoughtBuffer: thoughtBuffer,
              pendingToolCalls: pendingToolCalls,
              resolvePendingTool: resolvePendingTool,
            )) {
              ttftMs ??= stopwatch.elapsedMilliseconds;
              yield ev;
            }
          }

          if (!completed) {
            completed = true;
            final assembledToolCalls = _finalizeToolCalls(pendingToolCalls);
            for (final spec in assembledToolCalls) {
              yield LlmToolCallEvent(spec);
            }

            stopwatch.stop();
            final effectiveOutput = terminalOutputItems ??
                _sortedOutputItems(completedOutputItems);
            final rawReasoning = _buildRawReasoningDetails(effectiveOutput);
            final resolvedFinishReason = finishReason ??
                (assembledToolCalls.isNotEmpty ? 'tool_calls' : 'stop');

            yield LlmDoneEvent(
              LlmChatResponse(
                content: contentBuffer.toString(),
                thoughtText:
                    thoughtBuffer.isEmpty ? null : thoughtBuffer.toString(),
                rawReasoningDetails: rawReasoning,
                toolCalls: assembledToolCalls,
                finishReason: resolvedFinishReason,
                endpoint: endpointStr,
                usage: LlmUsageTelemetry(
                  promptTokens: promptTokens,
                  completionTokens: completionTokens,
                  totalTokens: totalTokens,
                  cachedTokens: cachedTokens,
                  cacheWriteTokens: cacheWriteTokens,
                  ttftMs: ttftMs ?? stopwatch.elapsedMilliseconds,
                  durationMs: stopwatch.elapsedMilliseconds,
                ),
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
          contentBuffer: contentBuffer,
          thoughtBuffer: thoughtBuffer,
          pendingToolCalls: pendingToolCalls,
          resolvePendingTool: resolvePendingTool,
        )) {
          ttftMs ??= stopwatch.elapsedMilliseconds;
          yield ev;
        }
      }

      final assembledToolCalls = _finalizeToolCalls(pendingToolCalls);
      for (final spec in assembledToolCalls) {
        yield LlmToolCallEvent(spec);
      }

      stopwatch.stop();
      final rawReasoning = _buildRawReasoningDetails(effectiveOutput);
      final resolvedFinishReason = finishReason ??
          (assembledToolCalls.isNotEmpty ? 'tool_calls' : 'stop');

      yield LlmDoneEvent(
        LlmChatResponse(
          content: contentBuffer.toString(),
          thoughtText: thoughtBuffer.isEmpty ? null : thoughtBuffer.toString(),
          rawReasoningDetails: rawReasoning,
          toolCalls: assembledToolCalls,
          finishReason: resolvedFinishReason,
          endpoint: endpointStr,
          usage: LlmUsageTelemetry(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            totalTokens: totalTokens,
            cachedTokens: cachedTokens,
            cacheWriteTokens: cacheWriteTokens,
            ttftMs: ttftMs ?? stopwatch.elapsedMilliseconds,
            durationMs: stopwatch.elapsedMilliseconds,
          ),
        ),
      );
    }
  }

  Stream<LlmStreamEvent> _parseNonStreamingResponse(
    Stream<List<int>> byteStream, {
    required Stopwatch stopwatch,
    required String endpointStr,
  }) async* {
    final rawJson = await byteStream.transform(utf8.decoder).join();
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

    final ttftMs = stopwatch.elapsedMilliseconds;
    final contentBuffer = StringBuffer();
    final thoughtBuffer = StringBuffer();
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
      contentBuffer: contentBuffer,
      thoughtBuffer: thoughtBuffer,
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

    var promptTokens = 0;
    var completionTokens = 0;
    int? totalTokens;
    int? cachedTokens;
    int? cacheWriteTokens;

    final usage = decoded['usage'];
    if (usage is Map) {
      final parsed = extractUsage(_deepCopyJsonMap(usage));
      promptTokens = parsed.promptTokens;
      completionTokens = parsed.completionTokens;
      totalTokens = parsed.totalTokens;
      cachedTokens = parsed.cachedTokens;
      cacheWriteTokens = parsed.cacheWriteTokens;
    }

    final assembledToolCalls = _finalizeToolCalls(pendingToolCalls);
    for (final spec in assembledToolCalls) {
      yield LlmToolCallEvent(spec);
    }

    stopwatch.stop();
    final status = decoded['status'];
    final finishReason = status == 'incomplete'
        ? _mapIncompleteReason(decoded['incomplete_details'])
        : (assembledToolCalls.isNotEmpty ? 'tool_calls' : 'stop');

    yield LlmDoneEvent(
      LlmChatResponse(
        content: contentBuffer.toString(),
        thoughtText: thoughtBuffer.isEmpty ? null : thoughtBuffer.toString(),
        rawReasoningDetails: _buildRawReasoningDetails(outputItems),
        toolCalls: assembledToolCalls,
        finishReason: finishReason,
        endpoint: endpointStr,
        usage: LlmUsageTelemetry(
          promptTokens: promptTokens,
          completionTokens: completionTokens,
          totalTokens: totalTokens,
          cachedTokens: cachedTokens,
          cacheWriteTokens: cacheWriteTokens,
          ttftMs: ttftMs,
          durationMs: stopwatch.elapsedMilliseconds,
        ),
      ),
    );
  }

  /// Maps non-2xx HTTP responses to structured [LlmDriverException] with secret redaction ([D-403]).
  LlmDriverException mapHttpError({
    required int statusCode,
    required String errorBody,
    required String endpointStr,
  }) {
    final reason = switch (statusCode) {
      401 || 403 => 'AUTH_FAILED',
      429 => 'RATE_LIMITED',
      400 || 404 || 422 => 'PROVIDER_BAD_REQUEST',
      >= 500 => 'PROVIDER_ERROR',
      _ => 'HTTP_$statusCode',
    };
    final redactedBody = redactor.redactString(errorBody).trim();
    return LlmDriverException(
      SyscallError(
        code: SyscallErrorCode.eprovider,
        reason: reason,
        message: redactedBody.isEmpty
            ? '$providerDisplayName HTTP $statusCode from $endpointStr.'
            : '$providerDisplayName HTTP $statusCode: $redactedBody',
        recoverable: statusCode == 429 || statusCode >= 500,
        details: <String, dynamic>{'statusCode': statusCode},
      ),
    );
  }

  /// Releases the internal HTTP client if owned by this driver.
  void close() {
    if (_ownsClient) {
      httpClient.close();
    }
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
  }) async {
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

    final httpRequest = http.Request('POST', endpoint)
      ..headers.addAll(headers)
      ..body = jsonEncode(body);

    try {
      return await _sendWithCancellation(httpRequest, cancelToken)
          .timeout(requestTimeout);
    } on LlmDriverException {
      rethrow;
    } on TimeoutException {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.etimedout,
          reason: 'PROVIDER_TIMEOUT',
          message:
              '$providerDisplayName request to $endpointStr timed out after ${requestTimeout.inMilliseconds}ms.',
          recoverable: true,
        ),
      );
    } catch (e) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'PROVIDER_UNREACHABLE',
          message: redactor.redactString(
            'Failed to connect to $providerDisplayName ($endpointStr): $e',
          ),
          recoverable: true,
        ),
      );
    }
  }

  Future<String> _readErrorBody(http.StreamedResponse response) async {
    try {
      return await response.stream
          .transform(utf8.decoder)
          .join()
          .timeout(const Duration(seconds: 5));
    } catch (_) {
      return '';
    }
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
    required StringBuffer contentBuffer,
    required StringBuffer thoughtBuffer,
    required Map<int, _PendingResponseToolCall> pendingToolCalls,
    required _PendingResponseToolCall Function({
      int? outputIndex,
      String? itemId,
    }) resolvePendingTool,
  }) {
    final emitted = <LlmStreamEvent>[];
    final needsText = contentBuffer.isEmpty;
    final needsThought = thoughtBuffer.isEmpty;
    final needsTools = pendingToolCalls.isEmpty;

    for (var i = 0; i < outputItems.length; i++) {
      final item = outputItems[i];
      final type = item['type'];
      if (type == 'reasoning' && needsThought) {
        final summary = item['summary'];
        if (summary is List) {
          for (final part in summary) {
            if (part is Map) {
              final text = part['text'];
              if (text is String && text.isNotEmpty) {
                thoughtBuffer.write(text);
                emitted.add(LlmThoughtDelta(text));
              }
            }
          }
        }
      } else if (type == 'message' && needsText) {
        final content = item['content'];
        if (content is String && content.isNotEmpty) {
          contentBuffer.write(content);
          emitted.add(LlmTextDelta(content));
        } else if (content is List) {
          for (final part in content) {
            if (part is Map) {
              final text = part['text'];
              if (text is String && text.isNotEmpty) {
                contentBuffer.write(text);
                emitted.add(LlmTextDelta(text));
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

  Future<http.StreamedResponse> _sendWithCancellation(
    http.Request request,
    CancellationToken? cancelToken,
  ) {
    final sendFuture = httpClient.send(request);
    if (cancelToken == null) {
      return sendFuture;
    }
    return Future.any<http.StreamedResponse>(<Future<http.StreamedResponse>>[
      sendFuture,
      cancelToken.onCancel.then<http.StreamedResponse>((_) {
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message:
                '$providerDisplayName request cancelled while awaiting response.',
            recoverable: true,
          ),
        );
      }),
    ]);
  }

  Stream<String> _withStreamCancellation(
    Stream<String> source,
    CancellationToken? cancelToken,
  ) {
    if (cancelToken == null) {
      return source;
    }
    late final StreamController<String> controller;
    StreamSubscription<String>? sub;
    var cancelledByToken = false;

    controller = StreamController<String>(
      onListen: () {
        if (cancelToken.isCancelled) {
          controller.addError(
            LlmDriverException(
              SyscallError(
                code: SyscallErrorCode.ecancelled,
                reason: 'CANCELLED',
                message: '$providerDisplayName stream cancelled.',
                recoverable: true,
              ),
            ),
          );
          controller.close();
          return;
        }
        sub = source.listen(
          controller.add,
          onError: (Object error, StackTrace stack) {
            if (!controller.isClosed) {
              controller.addError(
                LlmDriverException(
                  SyscallError(
                    code: SyscallErrorCode.eprovider,
                    reason: 'STREAM_READ_ERROR',
                    message: redactor
                        .redactString('$providerDisplayName stream error: $error'),
                    recoverable: true,
                  ),
                ),
                stack,
              );
            }
          },
          onDone: () {
            if (!cancelledByToken && !controller.isClosed) {
              controller.close();
            }
          },
          cancelOnError: true,
        );
        cancelToken.onCancel.then((_) async {
          cancelledByToken = true;
          await sub?.cancel();
          if (!controller.isClosed) {
            controller.addError(
              LlmDriverException(
                SyscallError(
                  code: SyscallErrorCode.ecancelled,
                  reason: 'CANCELLED',
                  message: '$providerDisplayName stream cancelled.',
                  recoverable: true,
                ),
              ),
            );
            await controller.close();
          }
        });
      },
      onCancel: () async {
        await sub?.cancel();
      },
    );

    return controller.stream;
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
