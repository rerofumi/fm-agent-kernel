import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'open_ai_compat_driver.dart';
import 'reasoning_effort_mapper.dart';

/// Request/usage/replay wire codec for OpenAI `/v1/responses` API ([D-402], [D-403], [D-605], [D-1909]).
final class OpenAiResponsesWireCodec {
  const OpenAiResponsesWireCodec._();

  /// Format tag stored inside `rawReasoningDetails` for stateless Responses API output replay.
  static const String reasoningDetailsFormat = 'openai-responses-v1';

  /// Converts [SyscallToolSchema] entries into flat Responses API function tool definitions.
  static List<Map<String, dynamic>> buildTools(LlmChatRequest request) {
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
  static Map<String, dynamic> buildRequestBody(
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
              : extractReplayableOutputItems(msg.rawReasoningDetails);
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

    final reasoningModel =
        ReasoningEffortMapper.isOpenAiReasoningModel(request.model.modelName);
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

  /// Returns `true` when [requestBody] contains at least one replayed `reasoning` input item.
  static bool hasReplayedReasoningItem(Map<String, dynamic> requestBody) {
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

  /// Extracts verbatim replayable output items from `rawReasoningDetails`, filtering out redacted items.
  static List<Map<String, dynamic>>? extractReplayableOutputItems(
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
      final copy = deepCopyJsonMap(rawItem);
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

  /// Builds `rawReasoningDetails` envelope from terminal `output` items when encrypted reasoning is present.
  static Object? buildRawReasoningDetails(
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
          replayable.add(deepCopyJsonMap(item));
        }
        continue;
      }
      replayable.add(deepCopyJsonMap(item));
    }
    if (!hasEncryptedReasoning || replayable.isEmpty) {
      return null;
    }
    return <String, dynamic>{
      'format': reasoningDetailsFormat,
      'output': List<Map<String, dynamic>>.unmodifiable(replayable),
    };
  }

  /// Deep-copies a dynamic JSON map into a `Map<String, dynamic>`.
  static Map<String, dynamic> deepCopyJsonMap(Map<dynamic, dynamic> source) {
    return <String, dynamic>{
      for (final entry in source.entries)
        entry.key.toString(): _deepCopyJsonValue(entry.value),
    };
  }

  static dynamic _deepCopyJsonValue(Object? value) {
    if (value is Map) {
      return deepCopyJsonMap(value);
    }
    if (value is List) {
      return value.map<dynamic>(_deepCopyJsonValue).toList(growable: false);
    }
    return value;
  }
}
