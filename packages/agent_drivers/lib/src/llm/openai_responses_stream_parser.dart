import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'llm_http_transport.dart';
import 'llm_sse_decoder.dart';
import 'llm_wire_json_codec.dart';
import 'openai_responses_wire_codec.dart';

/// SSE & non-streaming response parser for OpenAI `/v1/responses` ([D-605], [D-1304], [D-1909]).
final class OpenAiResponsesStreamParser {
  const OpenAiResponsesStreamParser._();

  static const LlmSseDecoder _sseDecoder = LlmSseDecoder();

  /// Parses an OpenAI `/v1/responses` SSE byte stream and guarantees
  /// [LlmToolCallEvent] and [LlmDoneEvent] emission on terminal event or EOF.
  static Stream<LlmStreamEvent> parseResponsesSseStream(
    Stream<List<int>> byteStream, {
    required LlmHttpTransport transport,
    required SecretRedactor redactor,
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
      transport: transport,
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
            final item = OpenAiResponsesWireCodec.deepCopyJsonMap(rawItem);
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
            final item = OpenAiResponsesWireCodec.deepCopyJsonMap(rawItem);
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
            final respMap = OpenAiResponsesWireCodec.deepCopyJsonMap(rawResp);
            final usage = respMap['usage'];
            if (usage is Map) {
              final parsed = OpenAiResponsesWireCodec.extractUsage(
                OpenAiResponsesWireCodec.deepCopyJsonMap(usage),
              );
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
                  .map(OpenAiResponsesWireCodec.deepCopyJsonMap)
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
            final assembledToolCalls = _finalizeToolCalls(
              pendingToolCalls,
              redactor: redactor,
            );
            for (final spec in assembledToolCalls) {
              yield LlmToolCallEvent(spec);
            }
            final effectiveOutput = terminalOutputItems ??
                _sortedOutputItems(completedOutputItems);
            yield LlmDoneEvent(
              accumulator.buildResponse(
                toolCalls: assembledToolCalls,
                rawReasoningDetails:
                    OpenAiResponsesWireCodec.buildRawReasoningDetails(
                  effectiveOutput,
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
          accumulator: accumulator,
          pendingToolCalls: pendingToolCalls,
          resolvePendingTool: resolvePendingTool,
        )) {
          yield ev;
        }
      }

      final assembledToolCalls = _finalizeToolCalls(
        pendingToolCalls,
        redactor: redactor,
      );
      for (final spec in assembledToolCalls) {
        yield LlmToolCallEvent(spec);
      }

      yield LlmDoneEvent(
        accumulator.buildResponse(
          toolCalls: assembledToolCalls,
          rawReasoningDetails:
              OpenAiResponsesWireCodec.buildRawReasoningDetails(
            effectiveOutput,
          ),
        ),
      );
    }
  }

  /// Parses a non-streaming OpenAI `/v1/responses` JSON byte stream.
  static Stream<LlmStreamEvent> parseNonStreamingResponse(
    Stream<List<int>> byteStream, {
    required String providerDisplayName,
    required SecretRedactor redactor,
    required Stopwatch stopwatch,
    required String endpointStr,
  }) async* {
    final decoded = await LlmWireJsonCodec.decodeResponseJsonObjectStream(
      byteStream,
      providerLabel: providerDisplayName,
      redactor: redactor,
    );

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
            .map(OpenAiResponsesWireCodec.deepCopyJsonMap)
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
      final parsed = OpenAiResponsesWireCodec.extractUsage(
        OpenAiResponsesWireCodec.deepCopyJsonMap(usage),
      );
      accumulator.recordUsage(
        promptTokens: parsed.promptTokens,
        completionTokens: parsed.completionTokens,
        totalTokens: parsed.totalTokens,
        cachedTokens: parsed.cachedTokens,
        cacheWriteTokens: parsed.cacheWriteTokens,
      );
    }

    final assembledToolCalls = _finalizeToolCalls(
      pendingToolCalls,
      redactor: redactor,
    );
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
        rawReasoningDetails:
            OpenAiResponsesWireCodec.buildRawReasoningDetails(outputItems),
      ),
    );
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

  static List<LlmToolCallSpec> _finalizeToolCalls(
    Map<int, _PendingResponseToolCall> pendingToolCalls, {
    required SecretRedactor redactor,
  }) {
    if (pendingToolCalls.isEmpty) {
      return const <LlmToolCallSpec>[];
    }
    final sortedKeys = pendingToolCalls.keys.toList()..sort();
    final specs = <LlmToolCallSpec>[];
    for (final idx in sortedKeys) {
      final pending = pendingToolCalls[idx]!;
      final parsedArgs = LlmWireJsonCodec.decodeToolArgumentsObject(
        pending.argumentsBuffer.toString(),
        toolName: pending.name,
        redactor: redactor,
      );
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
}

class _PendingResponseToolCall {
  String? itemId;
  String? callId;
  String name = '';
  final StringBuffer argumentsBuffer = StringBuffer();
}
