import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'llm_http_transport.dart';
import 'llm_sse_decoder.dart';
import 'llm_wire_json_codec.dart';
import 'reasoning_effort_mapper.dart';

/// Request/response wire codec for Google Gemini `v1beta` REST & SSE APIs ([D-404], [D-607], [D-1909]).
final class GeminiWireCodec {
  const GeminiWireCodec._();

  static const LlmSseDecoder _sseDecoder = LlmSseDecoder();

  static const Set<String> _unsupportedSchemaKeys = <String>{
    r'$schema',
    r'$id',
    r'$defs',
    'definitions',
    'additionalProperties',
    'default',
  };

  /// Extracts concatenated Segment 0 `systemInstruction` payload, or `null` when empty.
  static Map<String, dynamic>? extractSystemInstruction(LlmChatRequest request) {
    final systemTexts = <String>[];
    for (final msg in request.prompt.messages) {
      if (msg.role == ProjectedRole.system && msg.content.trim().isNotEmpty) {
        systemTexts.add(msg.content);
      }
    }
    if (systemTexts.isEmpty) {
      return null;
    }
    return <String, dynamic>{
      'parts': <Map<String, dynamic>>[
        <String, dynamic>{'text': systemTexts.join('\n\n')},
      ],
    };
  }

  /// Extracts Gemini `functionDeclarations` tool list with schema sanitization, or `null` when empty.
  static List<Map<String, dynamic>>? extractTools(LlmChatRequest request) {
    if (request.prompt.tools.isEmpty) {
      return null;
    }
    return <Map<String, dynamic>>[
      <String, dynamic>{
        'functionDeclarations': request.prompt.tools
            .map(
              (t) => <String, dynamic>{
                'name': t.name,
                'description': t.description,
                'parameters': sanitizeSchemaForGemini(t.parametersJsonSchema),
              },
            )
            .toList(growable: false),
      },
    ];
  }

  /// Recursively sanitizes JSON Schema for Gemini `functionDeclarations` ([D-404]).
  ///
  /// Strips unsupported keywords and converts JSON Schema `type` arrays (e.g.
  /// `["string", "null"]`) to Gemini's single `type` string plus `nullable: true`.
  static Object? sanitizeSchemaForGemini(Object? schema) {
    if (schema is Map) {
      final result = <String, dynamic>{};
      for (final entry in schema.entries) {
        final key = entry.key.toString();
        if (_unsupportedSchemaKeys.contains(key)) {
          continue;
        }
        if (key == 'type' && entry.value is List) {
          final types = (entry.value as List)
              .map((e) => e.toString())
              .toList(growable: false);
          final isNullable = types.contains('null');
          final nonNullTypes =
              types.where((t) => t != 'null').toList(growable: false);
          if (nonNullTypes.isNotEmpty) {
            result['type'] = nonNullTypes.first;
          }
          if (isNullable) {
            result['nullable'] = true;
          }
          continue;
        }
        result[key] = sanitizeSchemaForGemini(entry.value);
      }
      return result;
    }
    if (schema is List) {
      return schema.map(sanitizeSchemaForGemini).toList(growable: false);
    }
    return schema;
  }

  /// Projects [LlmChatRequest] into Gemini `v1beta` JSON request payload ([D-404], [D-607]).
  ///
  /// When [cachedContentName] is provided and non-empty, sets `cachedContent` and omits
  /// `systemInstruction`, `tools`, and `toolConfig` as required by the Gemini API.
  static Map<String, dynamic> buildRequestBody(
    LlmChatRequest request, {
    String? cachedContentName,
  }) {
    final useCachedContent =
        cachedContentName != null && cachedContentName.isNotEmpty;
    final systemInstruction =
        useCachedContent ? null : extractSystemInstruction(request);
    final contents = <Map<String, dynamic>>[];

    final messages = request.prompt.messages;
    var i = 0;
    while (i < messages.length) {
      final msg = messages[i];
      switch (msg.role) {
        case ProjectedRole.system:
          i++;
        case ProjectedRole.user:
          if (msg.images.isEmpty) {
            contents.add(<String, dynamic>{
              'role': 'user',
              'parts': <Map<String, dynamic>>[
                <String, dynamic>{'text': msg.content},
              ],
            });
          } else {
            final parts = <Map<String, dynamic>>[];
            if (msg.content.isNotEmpty) {
              parts.add(<String, dynamic>{'text': msg.content});
            }
            for (final img in msg.images) {
              final bytes = request.requireImageBytes(img);
              final b64 = base64Encode(bytes);
              parts.add(<String, dynamic>{
                'inlineData': <String, dynamic>{
                  'mimeType': img.mimeType,
                  'data': b64,
                },
              });
            }
            contents.add(<String, dynamic>{
              'role': 'user',
              'parts': parts,
            });
          }
          i++;
        case ProjectedRole.assistant:
          final parts = _buildModelParts(msg);
          contents.add(<String, dynamic>{
            'role': 'model',
            'parts': parts,
          });
          i++;
        case ProjectedRole.tool:
          // Coalesce consecutive tool responses into a single `user` turn ([D-404]).
          final toolParts = <Map<String, dynamic>>[];
          while (i < messages.length && messages[i].role == ProjectedRole.tool) {
            final toolMsg = messages[i];
            final fnName = (toolMsg.toolName != null &&
                    toolMsg.toolName!.trim().isNotEmpty)
                ? toolMsg.toolName!.trim()
                : 'unknown';
            toolParts.add(<String, dynamic>{
              'functionResponse': <String, dynamic>{
                'name': fnName,
                'response': _decodeToolResponse(toolMsg.content),
              },
            });
            i++;
          }
          contents.add(<String, dynamic>{
            'role': 'user',
            'parts': toolParts,
          });
      }
    }

    final body = <String, dynamic>{
      if (useCachedContent) 'cachedContent': cachedContentName,
      if (!useCachedContent && systemInstruction != null)
        'systemInstruction': systemInstruction,
      'contents': contents,
    };

    if (!useCachedContent) {
      final tools = extractTools(request);
      if (tools != null) {
        body['tools'] = tools;
      }
    }

    final effortResolution = ReasoningEffortMapper.resolveGemini(
      request.model.modelName,
      request.reasoningEffort,
    );

    final generationConfig = <String, dynamic>{
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.maxTokens != null) 'maxOutputTokens': request.maxTokens,
      if (effortResolution.action == ReasoningEffortWireAction.sendEffort)
        'thinkingConfig': <String, dynamic>{
          'thinkingLevel': effortResolution.wireValue,
        },
    };
    if (generationConfig.isNotEmpty) {
      body['generationConfig'] = generationConfig;
    }

    return body;
  }

  /// Parses a Gemini `streamGenerateContent?alt=sse` byte stream.
  static Stream<LlmStreamEvent> parseSseStream(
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
    final collectedModelParts = <Map<String, dynamic>>[];
    var hasThoughtOrSignature = false;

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

      final events = consumePayload(
        chunk,
        accumulator: accumulator,
        collectedModelParts: collectedModelParts,
        onThoughtOrSignature: () => hasThoughtOrSignature = true,
      );
      for (final ev in events) {
        yield ev;
      }
    }

    for (final spec in accumulator.directToolCalls) {
      yield LlmToolCallEvent(spec);
    }

    yield LlmDoneEvent(
      accumulator.buildResponse(
        toolCalls: accumulator.directToolCalls,
        rawReasoningDetails: hasThoughtOrSignature
            ? List<Map<String, dynamic>>.unmodifiable(collectedModelParts)
            : null,
      ),
    );
  }

  /// Parses a non-streaming Gemini `:generateContent` JSON byte stream.
  static Stream<LlmStreamEvent> parseNonStreamingResponse(
    Stream<List<int>> byteStream, {
    required SecretRedactor redactor,
    required Stopwatch stopwatch,
    required String endpointStr,
  }) async* {
    final decoded = await LlmWireJsonCodec.decodeResponseJsonObjectStream(
      byteStream,
      providerLabel: 'Gemini',
      redactor: redactor,
    );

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
    final collectedModelParts = <Map<String, dynamic>>[];
    var hasThoughtOrSignature = false;

    final events = consumePayload(
      decoded,
      accumulator: accumulator,
      collectedModelParts: collectedModelParts,
      onThoughtOrSignature: () => hasThoughtOrSignature = true,
    );
    for (final ev in events) {
      yield ev;
    }

    for (final spec in accumulator.directToolCalls) {
      yield LlmToolCallEvent(spec);
    }

    yield LlmDoneEvent(
      accumulator.buildResponse(
        toolCalls: accumulator.directToolCalls,
        rawReasoningDetails: hasThoughtOrSignature
            ? List<Map<String, dynamic>>.unmodifiable(collectedModelParts)
            : null,
      ),
    );
  }

  /// Consumes a single Gemini JSON response payload into [accumulator] and [collectedModelParts].
  static List<LlmStreamEvent> consumePayload(
    Map<String, dynamic> payload, {
    required StreamingChatAccumulator accumulator,
    required List<Map<String, dynamic>> collectedModelParts,
    required void Function() onThoughtOrSignature,
  }) {
    final emitted = <LlmStreamEvent>[];
    final candidates = payload['candidates'];
    if (candidates is List && candidates.isNotEmpty && candidates.first is Map) {
      final candidate = Map<String, dynamic>.from(candidates.first as Map);
      accumulator.recordFinishReason(candidate['finishReason'] as String?);
      final content = candidate['content'];
      if (content is Map) {
        final parts = content['parts'];
        if (parts is List) {
          for (final rawPart in parts) {
            if (rawPart is! Map) {
              continue;
            }
            final part = Map<String, dynamic>.from(rawPart);
            _appendCollectedPart(collectedModelParts, part);
            if (part['thought'] == true || part['thoughtSignature'] != null) {
              onThoughtOrSignature();
            }

            final text = part['text'];
            if (text is String && text.isNotEmpty) {
              if (part['thought'] == true) {
                final ev = accumulator.appendThought(text);
                if (ev != null) {
                  emitted.add(ev);
                }
              } else {
                final ev = accumulator.appendContent(text);
                if (ev != null) {
                  emitted.add(ev);
                }
              }
            }

            final fc = part['functionCall'];
            if (fc is Map) {
              final fcMap = Map<String, dynamic>.from(fc);
              final name = (fcMap['name'] as String?) ?? '';
              final args = fcMap['args'] is Map
                  ? Map<String, dynamic>.from(fcMap['args'] as Map)
                  : <String, dynamic>{};
              final nextIdx = accumulator.directToolCalls.length + 1;
              accumulator.addDirectToolCall(
                LlmToolCallSpec(
                  id: 'gemini_call_$nextIdx',
                  name: name,
                  arguments: args,
                ),
              );
            }
          }
        }
      }
    }

    final usage = payload['usageMetadata'];
    if (usage is Map) {
      final usageMap = Map<String, dynamic>.from(usage);
      final cached = (usageMap['cachedContentTokenCount'] as num?)?.toInt();
      accumulator.recordUsage(
        promptTokens: (usageMap['promptTokenCount'] as num?)?.toInt() ??
            accumulator.promptTokens,
        completionTokens: (usageMap['candidatesTokenCount'] as num?)?.toInt() ??
            accumulator.completionTokens,
        totalTokens: (usageMap['totalTokenCount'] as num?)?.toInt() ??
            accumulator.totalTokens,
        cachedTokens: cached ?? accumulator.cachedTokens,
      );
    }

    return emitted;
  }

  static List<Map<String, dynamic>> _buildModelParts(ProjectedMessage msg) {
    final rawDetails = msg.rawReasoningDetails;
    if (rawDetails is List && rawDetails.isNotEmpty) {
      final restored = <Map<String, dynamic>>[];
      for (final item in rawDetails) {
        if (item is Map) {
          restored.add(Map<String, dynamic>.from(item));
        }
      }
      if (restored.isNotEmpty) {
        return restored;
      }
    }

    final parts = <Map<String, dynamic>>[];
    if (msg.content.isNotEmpty) {
      parts.add(<String, dynamic>{'text': msg.content});
    }
    for (final tc in msg.toolCalls) {
      parts.add(<String, dynamic>{
        'functionCall': <String, dynamic>{
          'name': tc.name,
          'args': tc.arguments,
        },
      });
    }
    if (parts.isEmpty) {
      parts.add(<String, dynamic>{'text': ''});
    }
    return parts;
  }

  static Map<String, dynamic> _decodeToolResponse(String content) {
    final trimmed = content.trim();
    if (trimmed.isNotEmpty) {
      try {
        final decoded = jsonDecode(trimmed);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
      } on FormatException {
        // Non-JSON string falls back to wrapped object below.
      }
    }
    return <String, dynamic>{'result': content};
  }

  static void _appendCollectedPart(
    List<Map<String, dynamic>> target,
    Map<String, dynamic> part,
  ) {
    final isMergeableText = part['text'] is String &&
        part['functionCall'] == null &&
        part['thoughtSignature'] == null &&
        part.keys.every((k) => k == 'text' || k == 'thought');

    if (isMergeableText && target.isNotEmpty) {
      final last = target.last;
      final lastIsMergeable = last['text'] is String &&
          last['functionCall'] == null &&
          last['thoughtSignature'] == null &&
          last.keys.every((k) => k == 'text' || k == 'thought') &&
          (last['thought'] == true) == (part['thought'] == true);
      if (lastIsMergeable) {
        last['text'] = '${last['text']}${part['text']}';
        return;
      }
    }
    target.add(part);
  }
}
