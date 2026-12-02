import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import 'llm_http_transport.dart';

/// A single decoded Server-Sent Events (`event:` / `data:`) frame ([D-1304]).
final class LlmSseFrame {
  const LlmSseFrame({
    required this.data,
    this.event,
  });

  final String? event;
  final String data;

  bool get isDone => data == '[DONE]';
}

/// Shared Server-Sent Events decoder for all SSE LLM drivers ([D-1304]).
///
/// Decodes UTF-8 bytes with `allowMalformed: true`, splits lines, ignores empty
/// and comment (`:`) lines, tracks `event:` headers, and terminates cleanly on
/// `data: [DONE]` or HTTP EOF.
final class LlmSseDecoder {
  const LlmSseDecoder();

  /// Decodes raw HTTP response bytes into [LlmSseFrame] items.
  Stream<LlmSseFrame> decodeBytes(
    Stream<List<int>> byteStream, {
    LlmHttpTransport? transport,
    CancellationToken? cancelToken,
    bool stopOnDone = true,
  }) async* {
    final rawLines = byteStream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());
    final lineStream = transport != null
        ? transport.withStreamCancellation(rawLines, cancelToken)
        : rawLines;

    String? currentEvent;
    await for (final rawLine in lineStream) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        currentEvent = null;
        continue;
      }
      if (line.startsWith(':')) {
        continue;
      }
      if (line.startsWith('event:')) {
        currentEvent = line.substring('event:'.length).trim();
        continue;
      }
      if (!line.startsWith('data:')) {
        continue;
      }
      final payload = line.substring('data:'.length).trim();
      if (payload == '[DONE]') {
        if (stopOnDone) {
          break;
        }
        yield LlmSseFrame(event: currentEvent, data: payload);
        currentEvent = null;
        continue;
      }
      yield LlmSseFrame(event: currentEvent, data: payload);
      currentEvent = null;
    }
  }

  /// Decodes raw SSE bytes directly into JSON object payloads, throwing a
  /// redacted [LlmDriverException] (`INVALID_RESPONSE_FORMAT`) on malformed JSON.
  Stream<({String? event, Map<String, dynamic> json})> decodeJsonStream(
    Stream<List<int>> byteStream, {
    required LlmHttpTransport transport,
    CancellationToken? cancelToken,
  }) async* {
    await for (final frame in decodeBytes(
      byteStream,
      transport: transport,
      cancelToken: cancelToken,
      stopOnDone: true,
    )) {
      final Map<String, dynamic> chunk;
      try {
        final decoded = jsonDecode(frame.data);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Expected JSON object SSE payload.');
        }
        chunk = decoded;
      } on FormatException catch (e) {
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_RESPONSE_FORMAT',
            message: transport.redactor.redactString(
              'Invalid SSE JSON chunk from ${transport.providerDisplayName}: $e',
            ),
            recoverable: true,
          ),
        );
      }
      yield (event: frame.event, json: chunk);
    }
  }
}

/// Shared streaming and non-streaming chat response accumulator ([D-1304]).
///
/// Tracks TTFT (first significant text/thought/tool chunk), text and thought
/// buffers, usage/cache/cost telemetry, OpenAI-compatible indexed `tool_calls`
/// fragment assembly, and normalized `reasoning_details` merging ([D-604]).
class StreamingChatAccumulator {
  StreamingChatAccumulator({
    required this.stopwatch,
    required this.endpointStr,
    int? initialTtftMs,
  }) : ttftMs = initialTtftMs;

  final Stopwatch stopwatch;
  final String endpointStr;

  final StringBuffer contentBuffer = StringBuffer();
  final StringBuffer thoughtBuffer = StringBuffer();
  final Map<int, _PendingOpenAiToolCall> _pendingOpenAiToolCalls =
      <int, _PendingOpenAiToolCall>{};
  final List<LlmToolCallSpec> _directToolCalls = <LlmToolCallSpec>[];
  final ReasoningDetailsAccumulator reasoningDetails =
      ReasoningDetailsAccumulator();
  Object? singleReasoningDetails;

  int? ttftMs;
  int promptTokens = 0;
  int completionTokens = 0;
  int? totalTokens;
  int? cachedTokens;
  int? cacheWriteTokens;
  int? costMicroUsd;
  double? cacheDiscountUsd;
  String? finishReason;

  /// Records the first-token timestamp if not yet captured.
  void markFirstToken() {
    ttftMs ??= stopwatch.elapsedMilliseconds;
  }

  /// Appends [text] to the content buffer, records TTFT, and returns an
  /// [LlmTextDelta] (or `null` when [text] is empty).
  LlmTextDelta? appendContent(String? text) {
    if (text == null || text.isEmpty) {
      return null;
    }
    markFirstToken();
    contentBuffer.write(text);
    return LlmTextDelta(text);
  }

  /// Appends [thought] to the thought buffer, records TTFT, and returns an
  /// [LlmThoughtDelta] (or `null` when [thought] is empty).
  LlmThoughtDelta? appendThought(String? thought) {
    if (thought == null || thought.isEmpty) {
      return null;
    }
    markFirstToken();
    thoughtBuffer.write(thought);
    return LlmThoughtDelta(thought);
  }

  /// Updates [finishReason] when [reason] is non-empty.
  void recordFinishReason(String? reason) {
    if (reason != null && reason.isNotEmpty) {
      finishReason = reason;
    }
  }

  /// Updates token, cache, and cost telemetry fields.
  void recordUsage({
    required int promptTokens,
    required int completionTokens,
    int? totalTokens,
    int? cachedTokens,
    int? cacheWriteTokens,
    int? costMicroUsd,
    double? cacheDiscountUsd,
  }) {
    this.promptTokens = promptTokens;
    this.completionTokens = completionTokens;
    this.totalTokens = totalTokens;
    this.cachedTokens = cachedTokens;
    this.cacheWriteTokens = cacheWriteTokens;
    this.costMicroUsd = costMicroUsd;
    this.cacheDiscountUsd = cacheDiscountUsd;
  }

  /// Applies `timings.cache_n` fallback when `cachedTokens` was not reported in `usage`.
  void applyCacheNFallback(int? cacheN) {
    if ((cachedTokens == null || cachedTokens == 0) &&
        cacheN != null &&
        cacheN > 0) {
      cachedTokens = cacheN;
    }
  }

  /// Accumulates a `delta.reasoning_details` or `message.reasoning_details` value.
  void recordReasoningDetails(Object? rawDetails) {
    if (rawDetails == null) {
      return;
    }
    if (rawDetails is List) {
      reasoningDetails.addAll(rawDetails);
    } else {
      singleReasoningDetails = rawDetails;
    }
  }

  /// Accumulates OpenAI-compatible chunked `tool_calls` entries by `index`.
  void accumulateOpenAiToolCalls(List<dynamic> rawToolCalls) {
    markFirstToken();
    for (var i = 0; i < rawToolCalls.length; i++) {
      final raw = rawToolCalls[i];
      if (raw is! Map) {
        continue;
      }
      final tc = Map<String, dynamic>.from(raw);
      final idx = (tc['index'] as num?)?.toInt() ?? i;
      final pending = _pendingOpenAiToolCalls.putIfAbsent(
        idx,
        _PendingOpenAiToolCall.new,
      );

      final id = tc['id'];
      if (id is String && id.isNotEmpty) {
        pending.id = id;
      }

      final fn = tc['function'];
      if (fn is Map) {
        final fnMap = Map<String, dynamic>.from(fn);
        final name = fnMap['name'];
        if (name is String && name.isNotEmpty && pending.name.isEmpty) {
          pending.name = name;
        }
        final args = fnMap['arguments'];
        if (args is String) {
          pending.argumentsBuffer.write(args);
        } else if (args is Map) {
          pending.argumentsBuffer
            ..clear()
            ..write(jsonEncode(args));
        }
      }
    }
  }

  /// Finalizes accumulated OpenAI-compatible `tool_calls` into ordered [LlmToolCallSpec]s.
  List<LlmToolCallSpec> finalizeOpenAiToolCalls({
    required SecretRedactor redactor,
  }) {
    if (_pendingOpenAiToolCalls.isEmpty) {
      return const <LlmToolCallSpec>[];
    }
    final sortedKeys = _pendingOpenAiToolCalls.keys.toList()..sort();
    final specs = <LlmToolCallSpec>[];
    for (final idx in sortedKeys) {
      final pending = _pendingOpenAiToolCalls[idx]!;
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
      final id = (pending.id != null && pending.id!.isNotEmpty)
          ? pending.id!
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

  /// Records a complete tool call emitted directly by a provider (e.g. Gemini, Ollama).
  void addDirectToolCall(LlmToolCallSpec spec) {
    markFirstToken();
    _directToolCalls.add(spec);
  }

  /// Direct tool calls accumulated so far.
  List<LlmToolCallSpec> get directToolCalls => _directToolCalls;

  /// Stops [stopwatch] and builds the terminal [LlmChatResponse].
  LlmChatResponse buildResponse({
    required List<LlmToolCallSpec> toolCalls,
    Object? rawReasoningDetails,
    String? finishReasonOverride,
    bool fallbackTtftToDuration = true,
  }) {
    stopwatch.stop();
    final resolvedFinishReason = finishReasonOverride ??
        (toolCalls.isNotEmpty
            ? (finishReason ?? 'tool_calls')
            : (finishReason ?? 'stop'));

    return LlmChatResponse(
      content: contentBuffer.toString(),
      thoughtText: thoughtBuffer.isEmpty ? null : thoughtBuffer.toString(),
      rawReasoningDetails: rawReasoningDetails,
      toolCalls: toolCalls,
      finishReason: resolvedFinishReason,
      endpoint: endpointStr,
      usage: LlmUsageTelemetry(
        promptTokens: promptTokens,
        completionTokens: completionTokens,
        totalTokens: totalTokens,
        cachedTokens: cachedTokens,
        cacheWriteTokens: cacheWriteTokens,
        costMicroUsd: costMicroUsd,
        cacheDiscountUsd: cacheDiscountUsd,
        ttftMs: fallbackTtftToDuration
            ? (ttftMs ?? stopwatch.elapsedMilliseconds)
            : ttftMs,
        durationMs: stopwatch.elapsedMilliseconds,
      ),
    );
  }
}

class _PendingOpenAiToolCall {
  String? id;
  String name = '';
  final StringBuffer argumentsBuffer = StringBuffer();
}

final class _ReasoningDetailKey {
  const _ReasoningDetailKey({
    required this.index,
    required this.type,
    required this.id,
    required this.format,
  });

  final int? index;
  final String? type;
  final String? id;
  final String? format;

  bool get isIdentifiable =>
      index != null || type != null || id != null || format != null;

  @override
  bool operator ==(Object other) {
    return other is _ReasoningDetailKey &&
        other.index == index &&
        other.type == type &&
        other.id == id &&
        other.format == format;
  }

  @override
  int get hashCode => Object.hash(index, type, id, format);
}

/// Normalizes and merges chunked SSE `delta.reasoning_details` entries keyed by
/// `(index, type, id, format)` ([D-604], [D-1304]).
class ReasoningDetailsAccumulator {
  final List<dynamic> _items = <dynamic>[];
  final Map<_ReasoningDetailKey, int> _keyToIndex = <_ReasoningDetailKey, int>{};

  void addAll(List<dynamic> chunk) {
    for (final Object? item in chunk) {
      if (item is! Map) {
        _items.add(item);
        continue;
      }
      final map = item is Map<String, dynamic>
          ? Map<String, dynamic>.from(item)
          : <String, dynamic>{
              for (final entry in item.entries)
                entry.key.toString(): entry.value,
            };

      final rawIndex = map['index'];
      final index = rawIndex is num ? rawIndex.toInt() : null;
      final rawType = map['type'];
      final type = rawType is String ? rawType : null;
      final rawId = map['id'];
      final id = rawId is String ? rawId : null;
      final rawFormat = map['format'];
      final format = rawFormat is String ? rawFormat : null;

      final key = _ReasoningDetailKey(
        index: index,
        type: type,
        id: id,
        format: format,
      );
      if (!key.isIdentifiable) {
        _items.add(map);
        continue;
      }

      final existingIdx = _keyToIndex[key];
      if (existingIdx == null) {
        _items.add(map);
        _keyToIndex[key] = _items.length - 1;
        continue;
      }

      final existing = _items[existingIdx] as Map<String, dynamic>;
      _mergeInto(existing, map, type);
    }
  }

  static void _mergeInto(
    Map<String, dynamic> existing,
    Map<String, dynamic> incoming,
    String? type,
  ) {
    for (final entry in incoming.entries) {
      final k = entry.key;
      final v = entry.value;
      if (k == 'index' || k == 'type' || k == 'id' || k == 'format') {
        continue;
      }
      if (type == 'reasoning.text') {
        if (k == 'text' && v is String) {
          final prev = existing['text'];
          existing['text'] = prev is String ? '$prev$v' : v;
          continue;
        }
        if (k == 'signature' && v is String) {
          if (v.isNotEmpty) {
            existing['signature'] = v;
          }
          continue;
        }
      } else if (type == 'reasoning.summary') {
        if (k == 'summary' && v is String) {
          final prev = existing['summary'];
          existing['summary'] = prev is String ? '$prev$v' : v;
          continue;
        }
      } else if (type == 'reasoning.encrypted') {
        if (k == 'data' && v is String) {
          final prev = existing['data'];
          existing['data'] = prev is String ? '$prev$v' : v;
          continue;
        }
      }
      if (v != null) {
        existing[k] = v;
      }
    }
  }

  List<dynamic> toList() => List<dynamic>.unmodifiable(_items);

  /// Merges a sequence of `reasoning_details` chunks into a single normalized list.
  static List<dynamic> mergeChunks(List<List<dynamic>> chunks) {
    final accumulator = ReasoningDetailsAccumulator();
    for (final chunk in chunks) {
      accumulator.addAll(chunk);
    }
    return accumulator.toList();
  }
}
