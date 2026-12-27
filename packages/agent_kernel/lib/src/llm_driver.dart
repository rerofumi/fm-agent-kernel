import 'dart:typed_data';

import 'cancellation.dart';
import 'context_memory.dart';
import 'prompt_cache_miss_monitor.dart';
import 'reasoning_effort.dart';
import 'syscall_error.dart';

/// Supported LLM provider identifiers ([D-002], [D-008], [D-009], [D-402], [D-3201]).
final class LlmProviderId {
  const LlmProviderId._(this.id, {required this.isBuiltin});

  final String id;
  final bool isBuiltin;

  /// Valid syntax pattern for provider identifiers ([D-3201]).
  static final RegExp idPattern = RegExp(r'^[a-z0-9][a-z0-9_-]{0,63}$');

  static const LlmProviderId localOllama =
      LlmProviderId._('local-ollama', isBuiltin: true);
  static const LlmProviderId ollamaCloud =
      LlmProviderId._('ollama-cloud', isBuiltin: true);
  static const LlmProviderId openRouter =
      LlmProviderId._('openrouter', isBuiltin: true);
  static const LlmProviderId openai =
      LlmProviderId._('openai', isBuiltin: true);
  static const LlmProviderId gemini =
      LlmProviderId._('gemini', isBuiltin: true);
  static const LlmProviderId nousPortal =
      LlmProviderId._('nous-portal', isBuiltin: true);
  static const LlmProviderId opencodeGo =
      LlmProviderId._('opencode-go', isBuiltin: true);
  static const LlmProviderId openaiCompat =
      LlmProviderId._('openai-compat', isBuiltin: true);

  /// Built-in 8 providers in canonical order ([D-3201]).
  static const List<LlmProviderId> values = <LlmProviderId>[
    localOllama,
    ollamaCloud,
    openRouter,
    openai,
    gemini,
    nousPortal,
    opencodeGo,
    openaiCompat,
  ];

  /// Parses [raw] only when it exactly matches one of the 8 built-in providers ([D-3201]).
  static LlmProviderId? tryParseBuiltin(String raw) {
    for (final value in values) {
      if (value.id == raw) {
        return value;
      }
    }
    return null;
  }

  /// Parses [raw] as a built-in provider or a syntactically valid dynamic provider ID ([D-3201]).
  static LlmProviderId? tryParse(String raw) {
    final builtin = tryParseBuiltin(raw);
    if (builtin != null) {
      return builtin;
    }
    if (idPattern.hasMatch(raw)) {
      return LlmProviderId._(raw, isBuiltin: false);
    }
    return null;
  }

  @override
  bool operator ==(Object other) => other is LlmProviderId && other.id == id;

  @override
  int get hashCode => id.hashCode;

  @override
  String toString() => 'LlmProviderId($id)';
}

/// Normalized `<providerId>/<modelName>` identifier split on the first `/` ([D-002], [D-3201]).
class ModelIdentifier {
  const ModelIdentifier({
    required this.provider,
    required this.modelName,
  });

  final LlmProviderId provider;
  final String modelName;

  /// Canonical `<providerId>/<modelName>` string.
  String get canonicalId => '${provider.id}/$modelName';

  /// Parses [raw] by splitting on the first `/`, returning `EINVAL` on invalid provider syntax or empty model.
  static SyscallResult<ModelIdentifier> parse(String raw) {
    final trimmed = raw.trim();
    final slashIdx = trimmed.indexOf('/');
    if (slashIdx <= 0) {
      return SyscallResult<ModelIdentifier>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_MODEL_IDENTIFIER',
          message:
              'Model identifier "$raw" must follow "<providerId>/<modelName>" format.',
          recoverable: true,
          hint:
              'Use local-ollama/<model>, ollama-cloud/<model>, openrouter/<model>, openai/<model>, gemini/<model>, nous-portal/<model>, opencode-go/<model>, openai-compat/<model>, or <dynamicProviderId>/<model>.',
        ),
      );
    }

    final providerStr = trimmed.substring(0, slashIdx);
    final modelName = trimmed.substring(slashIdx + 1).trim();
    final provider = LlmProviderId.tryParse(providerStr);
    if (provider == null) {
      return SyscallResult<ModelIdentifier>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_PROVIDER_ID',
          message: 'Invalid LLM provider identifier "$providerStr" in "$raw".',
          recoverable: true,
          hint:
              'Provider ID must match ^[a-z0-9][a-z0-9_-]{0,63}\$ (e.g. local-ollama, openai-compat, or a configured dynamic provider ID).',
        ),
      );
    }
    if (modelName.isEmpty) {
      return SyscallResult<ModelIdentifier>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_MODEL_NAME',
          message: 'Model name must not be empty in "$raw".',
          recoverable: true,
        ),
      );
    }

    return SyscallResult<ModelIdentifier>.success(
      ModelIdentifier(provider: provider, modelName: modelName),
    );
  }

  @override
  bool operator ==(Object other) {
    return other is ModelIdentifier &&
        other.provider == provider &&
        other.modelName == modelName;
  }

  @override
  int get hashCode => Object.hash(provider, modelName);

  @override
  String toString() => canonicalId;
}

/// Tool call specification returned by an LLM driver ([D-008]).
class LlmToolCallSpec {
  LlmToolCallSpec({
    required this.id,
    required this.name,
    required Map<String, dynamic> arguments,
  }) : arguments = Map<String, dynamic>.unmodifiable(arguments);

  final String id;
  final String name;
  final Map<String, dynamic> arguments;
}

/// Token, KV-cache, cost, and latency telemetry emitted on LLM completion ([D-008], [D-010], [D-1103]).
class LlmUsageTelemetry {
  const LlmUsageTelemetry({
    required this.promptTokens,
    required this.completionTokens,
    int? totalTokens,
    this.cachedTokens,
    this.cacheWriteTokens,
    this.costMicroUsd,
    this.cacheDiscountUsd,
    this.ttftMs,
    required this.durationMs,
    this.cacheMissWarning,
  }) : totalTokens = totalTokens ?? (promptTokens + completionTokens);

  final int promptTokens;
  final int completionTokens;
  final int totalTokens;
  final int? cachedTokens;
  final int? cacheWriteTokens;
  final int? costMicroUsd;
  final double? cacheDiscountUsd;
  final int? ttftMs;
  final int durationMs;
  final PromptCacheMissWarning? cacheMissWarning;

  /// Returns a copy of this telemetry with [cacheMissWarning] attached ([D-1103]).
  LlmUsageTelemetry withCacheMissWarning(PromptCacheMissWarning? warning) {
    return LlmUsageTelemetry(
      promptTokens: promptTokens,
      completionTokens: completionTokens,
      totalTokens: totalTokens,
      cachedTokens: cachedTokens,
      cacheWriteTokens: cacheWriteTokens,
      costMicroUsd: costMicroUsd,
      cacheDiscountUsd: cacheDiscountUsd,
      ttftMs: ttftMs,
      durationMs: durationMs,
      cacheMissWarning: warning,
    );
  }

  /// Cache hit rate rounded to 4 decimal places (`null` when [cachedTokens] is null or `promptTokens <= 0`).
  double? get cacheHitRate {
    if (cachedTokens == null || promptTokens <= 0) {
      return null;
    }
    return double.parse((cachedTokens! / promptTokens).toStringAsFixed(4));
  }
}

/// Final aggregated response from an [LlmDriver] stream ([D-008]).
class LlmChatResponse {
  LlmChatResponse({
    String? content,
    this.thoughtText,
    this.rawReasoningDetails,
    List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
    required this.usage,
    this.finishReason = 'stop',
    this.endpoint,
  })  : content = content ?? '',
        toolCalls = List<LlmToolCallSpec>.unmodifiable(toolCalls);

  final String content;
  final String? thoughtText;
  final Object? rawReasoningDetails;
  final List<LlmToolCallSpec> toolCalls;
  final LlmUsageTelemetry usage;
  final String finishReason;
  final String? endpoint;
}

/// Streaming events yielded by [LlmDriver.chatStream] ([D-008]).
sealed class LlmStreamEvent {
  const LlmStreamEvent();
}

/// Incremental reasoning/thinking chunk.
class LlmThoughtDelta extends LlmStreamEvent {
  const LlmThoughtDelta(this.text);

  final String text;
}

/// Incremental assistant message text chunk.
class LlmTextDelta extends LlmStreamEvent {
  const LlmTextDelta(this.text);

  final String text;
}

/// Tool call emitted during or at the end of a stream.
class LlmToolCallEvent extends LlmStreamEvent {
  const LlmToolCallEvent(this.toolCall);

  final LlmToolCallSpec toolCall;
}

/// Terminal event carrying the full [LlmChatResponse] and usage telemetry.
class LlmDoneEvent extends LlmStreamEvent {
  const LlmDoneEvent(this.response);

  final LlmChatResponse response;
}

/// Provider-agnostic request passed to [LlmDriver] ([D-008], [D-1003], [D-1705]).
class LlmChatRequest {
  LlmChatRequest({
    required this.sessionId,
    required this.sessionUuid,
    required this.model,
    required this.prompt,
    this.turnIndex = 0,
    this.temperature,
    this.maxTokens,
    this.stream = true,
    this.reasoningEffort,
    Map<String, Uint8List> resolvedImages = const <String, Uint8List>{},
    this.preflightVisionCapability = VisionCapability.unknown,
  }) : resolvedImages = Map<String, Uint8List>.unmodifiable(resolvedImages);

  final String sessionId;
  final String sessionUuid;
  final ModelIdentifier model;
  final ProjectedPrompt prompt;
  final int turnIndex;
  final double? temperature;
  final int? maxTokens;
  final bool stream;
  final ReasoningEffort? reasoningEffort;

  /// Pre-resolved image blob bytes keyed by `mediaId` for the current step only ([D-1705]).
  final Map<String, Uint8List> resolvedImages;

  /// Result of Stage 1 preflight vision capability check ([D-1712]).
  final VisionCapability preflightVisionCapability;

  /// True when this request includes any projected image attachment or resolved image bytes ([D-1705]).
  bool get hasImageInput =>
      resolvedImages.isNotEmpty ||
      prompt.messages.any((m) => m.images.isNotEmpty);

  /// Returns the pre-resolved bytes for [ref] or throws [LlmDriverException] (`ENOENT: MEDIA_BLOB_NOT_FOUND`).
  Uint8List requireImageBytes(ImageAttachmentRef ref) {
    final bytes = resolvedImages[ref.mediaId];
    if (bytes == null) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'MEDIA_BLOB_NOT_FOUND',
          message:
              'Image blob bytes for "${ref.mediaId}" were not resolved prior to request encoding.',
          recoverable: false,
        ),
      );
    }
    return bytes;
  }
}

/// Abstract LLM provider driver interface implemented in `agent_drivers` ([D-008]).
abstract interface class LlmDriver {
  LlmProviderId get providerId;

  /// Streams thought/text/tool events and terminates with [LlmDoneEvent].
  /// Provider failures should throw [LlmDriverException] or be returned safely by the syscall adapter.
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  });
}

/// Structured driver exception wrapping a [SyscallError] for clean mapping at the syscall boundary.
class LlmDriverException implements Exception {
  const LlmDriverException(this.error);

  final SyscallError error;

  @override
  String toString() => 'LlmDriverException($error)';
}
