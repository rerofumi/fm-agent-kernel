import 'package:agent_kernel/agent_kernel.dart';

import 'model_family_catalog.dart';

/// Wire action decided by [ReasoningEffortMapper] for a provider/model pair ([D-1004], [D-1005]).
enum ReasoningEffortWireAction {
  /// `request.reasoningEffort == null` (`B-01`: omit all reasoning/thinking keys).
  notRequested,

  /// Emit a string effort/level value (`reasoning.effort`, `thinkingLevel`, `think`, `reasoning_effort`).
  sendEffort,

  /// Emit a boolean `think` value (`false` / `true`) for Ollama models.
  sendBoolean,

  /// Requested effort was non-null, but the target model does not support reasoning/thinking (`B-03`, etc.).
  omitUnsupported,
}

/// Pure wire-resolution result shared across all 7 LLM drivers, [LlmRouter], and zero-HTTP diagnostics ([D-1004], [D-1005]).
final class ReasoningEffortWireResolution {
  const ReasoningEffortWireResolution({
    required this.action,
    this.requested,
    this.effectiveEffort,
    this.wireField,
    this.wireValue,
    required this.shifted,
    this.note,
  });

  const ReasoningEffortWireResolution.notRequested()
      : this(
          action: ReasoningEffortWireAction.notRequested,
          shifted: false,
        );

  final ReasoningEffortWireAction action;
  final ReasoningEffort? requested;
  final ReasoningEffort? effectiveEffort;
  final String? wireField;
  final Object? wireValue;
  final bool shifted;
  final String? note;

  /// String representation recorded in `LlmIoAuditRecord.effectiveReasoningEffort` ([D-1003], [D-1004]).
  String? get auditEffectiveValue => switch (action) {
        ReasoningEffortWireAction.notRequested => null,
        ReasoningEffortWireAction.omitUnsupported => 'omitted',
        ReasoningEffortWireAction.sendEffort ||
        ReasoningEffortWireAction.sendBoolean =>
          wireValue?.toString(),
      };

  @override
  bool operator ==(Object other) {
    return other is ReasoningEffortWireResolution &&
        other.action == action &&
        other.requested == requested &&
        other.effectiveEffort == effectiveEffort &&
        other.wireField == wireField &&
        other.wireValue == wireValue &&
        other.shifted == shifted &&
        other.note == note;
  }

  @override
  int get hashCode => Object.hash(
        action,
        requested,
        effectiveEffort,
        wireField,
        wireValue,
        shifted,
        note,
      );

  @override
  String toString() =>
      'ReasoningEffortWireResolution(action: $action, requested: ${requested?.wireValue}, effectiveEffort: ${effectiveEffort?.wireValue}, wireField: $wireField, wireValue: $wireValue, shifted: $shifted)';
}

/// Thinking capability classification for an Ollama model ([D-1005]).
enum OllamaThinkingMode {
  /// Model does not support thinking (sending `think: true` causes HTTP 400).
  none,

  /// Model accepts only boolean `think` (`false` / `true`).
  booleanOnly,

  /// Model accepts discrete string effort levels (and optionally `false`).
  levels,
}

/// Parsed or statically inferred Ollama thinking capability ([D-1005], `B-04`).
final class OllamaThinkingCapability {
  const OllamaThinkingCapability({
    required this.mode,
    this.supportedLevels = const <ReasoningEffort>[],
    this.supportsFalse = false,
  });

  const OllamaThinkingCapability.none()
      : this(
          mode: OllamaThinkingMode.none,
          supportedLevels: const <ReasoningEffort>[],
          supportsFalse: false,
        );

  const OllamaThinkingCapability.booleanOnly({bool supportsFalse = true})
      : this(
          mode: OllamaThinkingMode.booleanOnly,
          supportedLevels: const <ReasoningEffort>[],
          supportsFalse: supportsFalse,
        );

  final OllamaThinkingMode mode;
  final List<ReasoningEffort> supportedLevels;
  final bool supportsFalse;

  /// Pure parser for Ollama `POST /api/show` JSON payloads (`thinking.values`) ([D-1005]).
  ///
  /// Returns `null` when the payload omits `thinking` or `thinking.values` is missing/unrecognized,
  /// allowing the caller to fall back to the static offline family table.
  static OllamaThinkingCapability? tryParseShowPayload(
    Map<String, dynamic> payload,
  ) {
    final thinking = payload['thinking'];
    if (thinking is! Map) {
      return null;
    }
    final rawValues = thinking['values'];
    if (rawValues is! List) {
      return null;
    }
    if (rawValues.isEmpty) {
      return const OllamaThinkingCapability.none();
    }

    var hasFalse = false;
    var hasTrue = false;
    final parsedLevels = <ReasoningEffort>{};

    for (final item in rawValues) {
      if (item is bool) {
        if (item) {
          hasTrue = true;
        } else {
          hasFalse = true;
        }
      } else if (item is String) {
        final parsed = ReasoningEffort.tryParse(item);
        if (parsed != null) {
          parsedLevels.add(parsed);
        }
      }
    }

    if (parsedLevels.isNotEmpty) {
      if (hasFalse) {
        parsedLevels.add(ReasoningEffort.off);
      }
      final sorted = parsedLevels.toList(growable: false)
        ..sort((a, b) => a.rank.compareTo(b.rank));
      return OllamaThinkingCapability(
        mode: OllamaThinkingMode.levels,
        supportedLevels: List<ReasoningEffort>.unmodifiable(sorted),
        supportsFalse: hasFalse,
      );
    }

    if (hasFalse || hasTrue) {
      return OllamaThinkingCapability.booleanOnly(supportsFalse: hasFalse);
    }

    return null;
  }

  @override
  bool operator ==(Object other) {
    if (other is! OllamaThinkingCapability) {
      return false;
    }
    if (other.mode != mode ||
        other.supportsFalse != supportsFalse ||
        other.supportedLevels.length != supportedLevels.length) {
      return false;
    }
    for (var i = 0; i < supportedLevels.length; i++) {
      if (other.supportedLevels[i] != supportedLevels[i]) {
        return false;
      }
    }
    return true;
  }

  @override
  int get hashCode => Object.hash(
        mode,
        supportsFalse,
        Object.hashAll(supportedLevels),
      );

  @override
  String toString() =>
      'OllamaThinkingCapability(mode: $mode, supportedLevels: $supportedLevels, supportsFalse: $supportsFalse)';
}

/// Shared, zero-HTTP pure resolver for provider/model [ReasoningEffort] mapping ([D-1004], [D-1005], [D-1907]).
final class ReasoningEffortMapper {
  const ReasoningEffortMapper._();

  /// Returns `true` when [modelName] belongs to an OpenAI reasoning model family
  /// (`o1`, `o3`, `o4`, `gpt-5`, `gpt-6`, etc., case-insensitive).
  static bool isOpenAiReasoningModel(String modelName) {
    return ModelFamilyCatalog.isOpenAiReasoningModel(modelName);
  }

  /// Strips an optional `models/` prefix and surrounding whitespace from a Gemini model name.
  static String cleanGeminiModelName(String modelName) {
    return ModelFamilyCatalog.cleanGeminiModelName(modelName);
  }

  /// Returns `true` when [modelName] is a Gemini 3 or newer model (`B-03` guard).
  static bool isGemini3OrNewer(String modelName) {
    return ModelFamilyCatalog.isGemini3OrNewer(modelName);
  }

  /// Returns the supported [ReasoningEffort] levels for an OpenAI reasoning model,
  /// or `null` if [modelName] is not a reasoning model ([D-1005] §5.1, [D-1907]).
  static List<ReasoningEffort>? supportedLevelsForOpenAi(String modelName) {
    return ModelFamilyCatalog.lookupReasoningSpec(
      LlmProviderId.openai,
      modelName,
    )?.supportedEfforts;
  }

  /// Returns the supported [ReasoningEffort] levels for a Gemini 3+ model,
  /// or `null` for Gemini 2.5 and earlier (`B-03`, [D-1005] §5.3, [D-1907]).
  static List<ReasoningEffort>? supportedLevelsForGemini(String modelName) {
    return ModelFamilyCatalog.lookupReasoningSpec(
      LlmProviderId.gemini,
      modelName,
    )?.supportedEfforts;
  }

  /// Resolves OpenAI `/v1/responses` wire representation ([D-1005] §5.1).
  static ReasoningEffortWireResolution resolveOpenAi(
    String modelName,
    ReasoningEffort? requested,
  ) {
    if (requested == null) {
      return const ReasoningEffortWireResolution.notRequested();
    }
    final supported = supportedLevelsForOpenAi(modelName);
    if (supported == null) {
      return ReasoningEffortWireResolution(
        action: ReasoningEffortWireAction.omitUnsupported,
        requested: requested,
        shifted: true,
        note: 'Non-reasoning OpenAI model "$modelName"; reasoning omitted.',
      );
    }
    final shift = requested.shiftToNearest(supported);
    return ReasoningEffortWireResolution(
      action: ReasoningEffortWireAction.sendEffort,
      requested: requested,
      effectiveEffort: shift.effective,
      wireField: 'reasoning.effort',
      wireValue: shift.effective.openAiWireValue,
      shifted: shift.shifted,
    );
  }

  /// Resolves OpenRouter `/api/v1/chat/completions` wire representation ([D-1005] §5.2).
  ///
  /// Applies zero-HTTP subfamily nearest-shift for `openai/*` and `google/gemini-3+*`
  /// slugs to avoid HTTP 400 errors on mandatory-reasoning models while never generating
  /// Gemini `thinkingBudget` (`B-03`).
  static ReasoningEffortWireResolution resolveOpenRouter(
    String modelName,
    ReasoningEffort? requested,
  ) {
    if (requested == null) {
      return const ReasoningEffortWireResolution.notRequested();
    }
    final slug = modelName.trim().toLowerCase();

    if (slug.startsWith('openai/')) {
      final sub = slug.substring('openai/'.length);
      final supported = supportedLevelsForOpenAi(sub);
      if (supported == null) {
        return ReasoningEffortWireResolution(
          action: ReasoningEffortWireAction.omitUnsupported,
          requested: requested,
          shifted: true,
          note:
              'Non-reasoning OpenAI subfamily "$modelName" on OpenRouter; reasoning omitted.',
        );
      }
      final shift = requested.shiftToNearest(supported);
      return ReasoningEffortWireResolution(
        action: ReasoningEffortWireAction.sendEffort,
        requested: requested,
        effectiveEffort: shift.effective,
        wireField: 'reasoning.effort',
        wireValue: shift.effective.openAiWireValue,
        shifted: shift.shifted,
      );
    }

    if (slug.startsWith('google/gemini-')) {
      final sub = slug.substring('google/'.length);
      final supported = supportedLevelsForGemini(sub);
      if (supported != null) {
        final shift = requested.shiftToNearest(supported);
        return ReasoningEffortWireResolution(
          action: ReasoningEffortWireAction.sendEffort,
          requested: requested,
          effectiveEffort: shift.effective,
          wireField: 'reasoning.effort',
          wireValue: shift.effective.openAiWireValue,
          shifted: shift.shifted,
        );
      }
    }

    return ReasoningEffortWireResolution(
      action: ReasoningEffortWireAction.sendEffort,
      requested: requested,
      effectiveEffort: requested,
      wireField: 'reasoning.effort',
      wireValue: requested.openAiWireValue,
      shifted: false,
    );
  }

  /// Resolves Google Gemini `v1beta` wire representation (`B-03`, [D-1005] §5.3).
  static ReasoningEffortWireResolution resolveGemini(
    String modelName,
    ReasoningEffort? requested,
  ) {
    if (requested == null) {
      return const ReasoningEffortWireResolution.notRequested();
    }
    final supported = supportedLevelsForGemini(modelName);
    if (supported == null) {
      return ReasoningEffortWireResolution(
        action: ReasoningEffortWireAction.omitUnsupported,
        requested: requested,
        shifted: true,
        note:
            'Gemini model "$modelName" is below Gemini 3; thinkingConfig/thinkingBudget omitted.',
      );
    }
    final shift = requested.shiftToNearest(supported);
    return ReasoningEffortWireResolution(
      action: ReasoningEffortWireAction.sendEffort,
      requested: requested,
      effectiveEffort: shift.effective,
      wireField: 'generationConfig.thinkingConfig.thinkingLevel',
      wireValue: shift.effective.wireValue,
      shifted: shift.shifted,
    );
  }

  /// Static offline Ollama thinking capability table used when `/api/show` is unavailable
  /// or in zero-HTTP diagnostic paths ([D-1005] §5.4, `B-04`, [D-1907]).
  static OllamaThinkingCapability staticOllamaCapability(String modelName) {
    final spec = ModelFamilyCatalog.lookupReasoningSpec(
      LlmProviderId.localOllama,
      modelName,
    );
    if (spec == null) {
      // Unknown model fallback: safe boolean projection prevents silent thinking disable.
      return const OllamaThinkingCapability.booleanOnly(supportsFalse: true);
    }
    return switch (spec.ollamaThinkWireKind) {
      OllamaThinkWireKind.none => const OllamaThinkingCapability.none(),
      OllamaThinkWireKind.booleanOnly => OllamaThinkingCapability.booleanOnly(
          supportsFalse: spec.ollamaSupportsFalse,
        ),
      OllamaThinkWireKind.levels => OllamaThinkingCapability(
          mode: OllamaThinkingMode.levels,
          supportedLevels: spec.supportedEfforts ?? const <ReasoningEffort>[],
          supportsFalse: spec.ollamaSupportsFalse,
        ),
    };
  }

  /// Resolves Ollama `/api/chat` `think` wire representation ([D-1005] §5.4, `B-04`).
  static ReasoningEffortWireResolution resolveOllama(
    String modelName,
    ReasoningEffort? requested, {
    OllamaThinkingCapability? capability,
  }) {
    if (requested == null) {
      return const ReasoningEffortWireResolution.notRequested();
    }
    final effectiveCap = capability ?? staticOllamaCapability(modelName);
    switch (effectiveCap.mode) {
      case OllamaThinkingMode.none:
        return ReasoningEffortWireResolution(
          action: ReasoningEffortWireAction.omitUnsupported,
          requested: requested,
          shifted: true,
          note: 'Ollama model "$modelName" does not support thinking.',
        );
      case OllamaThinkingMode.booleanOnly:
        if (requested == ReasoningEffort.off) {
          return ReasoningEffortWireResolution(
            action: ReasoningEffortWireAction.sendBoolean,
            requested: requested,
            effectiveEffort: ReasoningEffort.off,
            wireField: 'think',
            wireValue: false,
            shifted: false,
          );
        }
        return ReasoningEffortWireResolution(
          action: ReasoningEffortWireAction.sendBoolean,
          requested: requested,
          effectiveEffort: requested,
          wireField: 'think',
          wireValue: true,
          shifted: true,
          note: 'Ollama boolean-only thinking model; projected to think: true.',
        );
      case OllamaThinkingMode.levels:
        if (effectiveCap.supportedLevels.isEmpty) {
          return ReasoningEffortWireResolution(
            action: ReasoningEffortWireAction.omitUnsupported,
            requested: requested,
            shifted: true,
            note: 'Ollama model "$modelName" reported empty thinking levels.',
          );
        }
        final shift = requested.shiftToNearest(effectiveCap.supportedLevels);
        if (shift.effective == ReasoningEffort.off &&
            effectiveCap.supportsFalse) {
          return ReasoningEffortWireResolution(
            action: ReasoningEffortWireAction.sendBoolean,
            requested: requested,
            effectiveEffort: ReasoningEffort.off,
            wireField: 'think',
            wireValue: false,
            shifted: shift.shifted,
          );
        }
        return ReasoningEffortWireResolution(
          action: ReasoningEffortWireAction.sendEffort,
          requested: requested,
          effectiveEffort: shift.effective,
          wireField: 'think',
          wireValue: shift.effective.wireValue,
          shifted: shift.shifted,
        );
    }
  }

  /// Resolves OpenAI-compatible Chat Completions (`nous-portal`, `openai-compat`) wire representation ([D-1005] §5.5).
  static ReasoningEffortWireResolution resolveOpenAiCompat(
    ReasoningEffort? requested,
  ) {
    if (requested == null) {
      return const ReasoningEffortWireResolution.notRequested();
    }
    return ReasoningEffortWireResolution(
      action: ReasoningEffortWireAction.sendEffort,
      requested: requested,
      effectiveEffort: requested,
      wireField: 'reasoning_effort',
      wireValue: requested.openAiWireValue,
      shifted: false,
    );
  }

  /// Zero-HTTP static entry point dispatching to the appropriate provider resolver ([D-1004], §3.2).
  static ReasoningEffortWireResolution resolveStatic(
    ModelIdentifier model,
    ReasoningEffort? requested, {
    OllamaThinkingCapability? cachedOllamaCapability,
  }) {
    return switch (model.provider) {
      LlmProviderId.openai => resolveOpenAi(model.modelName, requested),
      LlmProviderId.openRouter => resolveOpenRouter(model.modelName, requested),
      LlmProviderId.gemini => resolveGemini(model.modelName, requested),
      LlmProviderId.localOllama ||
      LlmProviderId.ollamaCloud =>
        resolveOllama(
          model.modelName,
          requested,
          capability: cachedOllamaCapability,
        ),
      LlmProviderId.nousPortal ||
      LlmProviderId.opencodeGo ||
      LlmProviderId.openaiCompat =>
        resolveOpenAiCompat(requested),
    };
  }
}
