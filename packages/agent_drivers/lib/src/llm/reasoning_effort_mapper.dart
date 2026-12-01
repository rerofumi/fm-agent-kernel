import 'package:agent_kernel/agent_kernel.dart';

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

/// Shared, zero-HTTP pure resolver for provider/model [ReasoningEffort] mapping ([D-1004], [D-1005]).
final class ReasoningEffortMapper {
  const ReasoningEffortMapper._();

  static final RegExp _openAiReasoningModelPattern = RegExp(
    r'^(o1|o3|o4|gpt-[5-9]|gpt-[1-9]\d+)(?:$|[-._])',
    caseSensitive: false,
  );

  static final RegExp _openAiGpt55PlusPattern = RegExp(
    r'^gpt-5\.[5-9](?:$|[-._])',
    caseSensitive: false,
  );

  static final RegExp _gemini3OrNewerPattern = RegExp(
    r'^gemini-(?:[3-9]|[1-9]\d+)(?:$|[.\-_])',
    caseSensitive: false,
  );

  static const List<ReasoningEffort> _allSevenLevels = ReasoningEffort.values;

  static const List<ReasoningEffort> _lowMediumHigh = <ReasoningEffort>[
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
  ];

  static const List<ReasoningEffort> _minimalLowMediumHigh = <ReasoningEffort>[
    ReasoningEffort.minimal,
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
  ];

  static const List<ReasoningEffort> _offLowMediumHigh = <ReasoningEffort>[
    ReasoningEffort.off,
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
  ];

  static const List<ReasoningEffort> _offLowMediumHighXhigh = <ReasoningEffort>[
    ReasoningEffort.off,
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
    ReasoningEffort.xhigh,
  ];

  static const List<ReasoningEffort> _mediumHighXhigh = <ReasoningEffort>[
    ReasoningEffort.medium,
    ReasoningEffort.high,
    ReasoningEffort.xhigh,
  ];

  static const List<ReasoningEffort> _lowMediumHighXhighMax = <ReasoningEffort>[
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
    ReasoningEffort.xhigh,
    ReasoningEffort.max,
  ];

  static const List<ReasoningEffort> _minimalToMax = <ReasoningEffort>[
    ReasoningEffort.minimal,
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
    ReasoningEffort.xhigh,
    ReasoningEffort.max,
  ];

  static const List<ReasoningEffort> _lowHigh = <ReasoningEffort>[
    ReasoningEffort.low,
    ReasoningEffort.high,
  ];

  static const List<ReasoningEffort> _lowMediumHighXhigh = <ReasoningEffort>[
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.high,
    ReasoningEffort.xhigh,
  ];

  static const List<ReasoningEffort> _qwen38Levels = <ReasoningEffort>[
    ReasoningEffort.off,
    ReasoningEffort.low,
    ReasoningEffort.medium,
    ReasoningEffort.xhigh,
  ];

  /// Returns `true` when [modelName] belongs to an OpenAI reasoning model family
  /// (`o1`, `o3`, `o4`, `gpt-5`, `gpt-6`, etc., case-insensitive).
  static bool isOpenAiReasoningModel(String modelName) {
    return _openAiReasoningModelPattern.hasMatch(modelName.trim());
  }

  /// Strips an optional `models/` prefix and surrounding whitespace from a Gemini model name.
  static String cleanGeminiModelName(String modelName) {
    var clean = modelName.trim();
    if (clean.startsWith('models/')) {
      clean = clean.substring('models/'.length);
    }
    return clean;
  }

  /// Returns `true` when [modelName] is a Gemini 3 or newer model (`B-03` guard).
  static bool isGemini3OrNewer(String modelName) {
    final clean = cleanGeminiModelName(modelName);
    return _gemini3OrNewerPattern.hasMatch(clean);
  }

  /// Returns the supported [ReasoningEffort] levels for an OpenAI reasoning model,
  /// or `null` if [modelName] is not a reasoning model ([D-1005] §5.1).
  static List<ReasoningEffort>? supportedLevelsForOpenAi(String modelName) {
    if (!isOpenAiReasoningModel(modelName)) {
      return null;
    }
    final m = modelName.trim().toLowerCase();

    // 1. o1 / o3 / o4 families
    if (_matchesTokenPrefix(m, 'o1') ||
        _matchesTokenPrefix(m, 'o3') ||
        _matchesTokenPrefix(m, 'o4')) {
      return _lowMediumHigh;
    }

    // 2. gpt-5.4-pro (must be checked before gpt-5.4)
    if (_matchesTokenPrefix(m, 'gpt-5.4-pro')) {
      return _mediumHighXhigh;
    }

    // 3. gpt-5.2, gpt-5.3, gpt-5.4
    if (_matchesTokenPrefix(m, 'gpt-5.2') ||
        _matchesTokenPrefix(m, 'gpt-5.3') ||
        _matchesTokenPrefix(m, 'gpt-5.4')) {
      return _offLowMediumHighXhigh;
    }

    // 4. gpt-5.1
    if (_matchesTokenPrefix(m, 'gpt-5.1')) {
      return _offLowMediumHigh;
    }

    // 5. gpt-5.5 .. gpt-5.9
    if (_openAiGpt55PlusPattern.hasMatch(m)) {
      return _allSevenLevels;
    }

    // 6. Other gpt-5* (gpt-5, gpt-5-mini, etc.)
    if (_matchesTokenPrefix(m, 'gpt-5')) {
      return _minimalLowMediumHigh;
    }

    // 7. gpt-6.1-sol
    if (_matchesTokenPrefix(m, 'gpt-6.1-sol')) {
      return _lowMediumHighXhighMax;
    }

    // 8. gpt-6-astra, gpt-6.2-astra, gpt-6.2-sol
    if (_matchesTokenPrefix(m, 'gpt-6-astra') ||
        _matchesTokenPrefix(m, 'gpt-6.2-astra') ||
        _matchesTokenPrefix(m, 'gpt-6.2-sol')) {
      return _minimalToMax;
    }

    // 9. Other gpt-6* / gpt-7+ future generation fallback
    return _allSevenLevels;
  }

  /// Returns the supported [ReasoningEffort] levels for a Gemini 3+ model,
  /// or `null` for Gemini 2.5 and earlier (`B-03`, [D-1005] §5.3).
  static List<ReasoningEffort>? supportedLevelsForGemini(String modelName) {
    final clean = cleanGeminiModelName(modelName).toLowerCase();
    if (!_gemini3OrNewerPattern.hasMatch(clean)) {
      return null;
    }

    // 1. gemini-3.1-pro*
    if (clean.startsWith('gemini-3.1-pro')) {
      return _lowMediumHigh;
    }

    // 2. gemini-3-pro*, gemini-3.0-pro*
    if (clean.startsWith('gemini-3-pro') ||
        clean.startsWith('gemini-3.0-pro')) {
      return _lowHigh;
    }

    // 3. gemini-3-flash*, gemini-3.0-flash*, gemini-3.1-flash-lite*, gemini-3.5-flash-lite*, gemini-3.6-flash*
    if (clean.startsWith('gemini-3-flash') ||
        clean.startsWith('gemini-3.0-flash') ||
        clean.startsWith('gemini-3.1-flash-lite') ||
        clean.startsWith('gemini-3.5-flash-lite') ||
        clean.startsWith('gemini-3.6-flash')) {
      return _minimalLowMediumHigh;
    }

    // 4. gemini-3.8-flash*, gemini-4-carbon*, gemini-4-argon*
    if (clean.startsWith('gemini-3.8-flash') ||
        clean.startsWith('gemini-4-carbon') ||
        clean.startsWith('gemini-4-argon')) {
      return _lowMediumHigh;
    }

    // 5. gemini-4-neon*, gemini-4-hydrogen*
    if (clean.startsWith('gemini-4-neon') ||
        clean.startsWith('gemini-4-hydrogen')) {
      return _lowMediumHighXhigh;
    }

    // 6. Generic gemini-3+ fallback
    return _lowMediumHigh;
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
  /// or in zero-HTTP diagnostic paths ([D-1005] §5.4, `B-04`).
  static OllamaThinkingCapability staticOllamaCapability(String modelName) {
    var base = modelName.trim().toLowerCase();
    final slashIdx = base.lastIndexOf('/');
    if (slashIdx >= 0) {
      base = base.substring(slashIdx + 1);
    }
    final atIdx = base.indexOf('@');
    if (atIdx >= 0) {
      base = base.substring(0, atIdx);
    }
    final colonIdx = base.indexOf(':');
    if (colonIdx >= 0) {
      base = base.substring(0, colonIdx);
    }

    // Known multi-level models
    if (_matchesTokenPrefix(base, 'gpt-oss')) {
      return const OllamaThinkingCapability(
        mode: OllamaThinkingMode.levels,
        supportedLevels: _lowMediumHigh,
        supportsFalse: false,
      );
    }
    if (_matchesTokenPrefix(base, 'qwen3.8')) {
      return const OllamaThinkingCapability(
        mode: OllamaThinkingMode.levels,
        supportedLevels: _qwen38Levels,
        supportsFalse: true,
      );
    }

    // Known boolean-only models
    if (_matchesTokenPrefix(base, 'gemma4') ||
        _matchesTokenPrefix(base, 'qwen3.5') ||
        _matchesTokenPrefix(base, 'deepseek3.1')) {
      return const OllamaThinkingCapability.booleanOnly(supportsFalse: true);
    }

    // Known non-thinking families (avoid HTTP 400 on `think: true`)
    if (base.startsWith('llama3') ||
        _matchesTokenPrefix(base, 'mistral') ||
        _matchesTokenPrefix(base, 'codellama') ||
        _matchesTokenPrefix(base, 'phi3') ||
        _matchesTokenPrefix(base, 'gemma2') ||
        _matchesTokenPrefix(base, 'gemma3') ||
        _matchesTokenPrefix(base, 'qwen2.5') ||
        base.startsWith('nomic-embed')) {
      return const OllamaThinkingCapability.none();
    }

    // Unknown model fallback: safe boolean projection prevents silent thinking disable.
    return const OllamaThinkingCapability.booleanOnly(supportsFalse: true);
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
      LlmProviderId.openaiCompat =>
        resolveOpenAiCompat(requested),
    };
  }

  static bool _matchesTokenPrefix(String value, String prefix) {
    if (value == prefix) {
      return true;
    }
    if (!value.startsWith(prefix)) {
      return false;
    }
    final next = value.codeUnitAt(prefix.length);
    return next == 0x2D /* '-' */ ||
        next == 0x2E /* '.' */ ||
        next == 0x5F /* '_' */;
  }
}
