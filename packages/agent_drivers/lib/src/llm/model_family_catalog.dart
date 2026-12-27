import 'package:agent_kernel/agent_kernel.dart';

/// OpenAI reasoning summary / encrypted-content wire mode ([D-1907]).
enum OpenAiReasoningSummaryMode {
  none,
  encryptedContent,
}

/// Gemini thinking configuration wire kind ([D-1907]).
enum GeminiThinkingWireKind {
  none,
  thinkingLevel,
}

/// Ollama `think` field wire kind ([D-1907]).
enum OllamaThinkWireKind {
  none,
  booleanOnly,
  levels,
}

/// Declarative capability and default limit specification for a model family ([D-1907]).
final class ModelFamilySpec {
  const ModelFamilySpec({
    required this.familyId,
    this.providerScope,
    required this.matchesModel,
    this.supportedEfforts,
    this.openAiReasoningSummaryMode = OpenAiReasoningSummaryMode.none,
    this.geminiThinkingWireKind = GeminiThinkingWireKind.none,
    this.ollamaThinkWireKind = OllamaThinkWireKind.none,
    this.ollamaSupportsFalse = false,
    this.staticVisionSupported,
    this.defaultContextWindowTokens,
    this.minExplicitCacheTokens,
    this.supportsGatewayTopLevelCacheControl = false,
    this.isExcludedNonChatModel = false,
  });

  final String familyId;
  final Set<LlmProviderId>? providerScope;
  final bool Function(String lowerModel) matchesModel;
  final List<ReasoningEffort>? supportedEfforts;
  final OpenAiReasoningSummaryMode openAiReasoningSummaryMode;
  final GeminiThinkingWireKind geminiThinkingWireKind;
  final OllamaThinkWireKind ollamaThinkWireKind;
  final bool ollamaSupportsFalse;
  final bool? staticVisionSupported;
  final int? defaultContextWindowTokens;
  final int? minExplicitCacheTokens;
  final bool supportsGatewayTopLevelCacheControl;
  final bool isExcludedNonChatModel;
}

/// Single source of truth for static model-family capabilities, limits, and exclusions ([D-1907]).
///
/// Centralizes model-prefix rules previously scattered across:
/// - `ReasoningEffortMapper`
/// - `VisionCapabilityResolver`
/// - `GatewayExplicitCachePolicy`
/// - `GeminiDriver.resolveMinCacheTokens`
/// - `ContextWindowResolver._resolveOpenAi`
/// - `ModelCatalogService`
abstract final class ModelFamilyCatalog {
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

  static const List<String> _openAiExcludedPrefixes = <String>[
    'whisper-',
    'tts-',
    'dall-e-',
    'text-embedding-',
    'embedding-',
    'omni-moderation-',
    'text-moderation-',
    'babbage-',
    'davinci-',
    'gpt-image-',
    'chatgpt-image-',
    'sora-',
    'gpt-audio',
    'gpt-live-',
  ];

  static const List<String> _openAiExcludedSubstrings = <String>[
    '-tts',
    '-realtime',
    '-transcribe',
  ];

  static const List<String> _decisionOnlyFamilyPrefixes = <String>[
    'd3',
    'd1',
    'clef',
    'jev',
    'nimble',
    'tev1',
    'gemini-decision',
    'autotrust',
  ];

  static const List<String> _explicitGatewayQwenPrefixes = <String>[
    'qwen/qwen3-coder-flash',
    'qwen/qwen3.7',
    'qwen/qwen3.5',
    'qwen/qwen3-max',
    'qwen/qwen-plus',
    'qwen/qwen-turbo',
  ];

  /// Ordered OpenAI reasoning model-family specifications.
  static final List<ModelFamilySpec> _openAiReasoningSpecs = <ModelFamilySpec>[
    ModelFamilySpec(
      familyId: 'openai-o-series',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) =>
          matchesTokenPrefix(m, 'o1') ||
          matchesTokenPrefix(m, 'o3') ||
          matchesTokenPrefix(m, 'o4'),
      supportedEfforts: _lowMediumHigh,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-5.4-pro',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => matchesTokenPrefix(m, 'gpt-5.4-pro'),
      supportedEfforts: _mediumHighXhigh,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-5.2-to-5.4',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) =>
          matchesTokenPrefix(m, 'gpt-5.2') ||
          matchesTokenPrefix(m, 'gpt-5.3') ||
          matchesTokenPrefix(m, 'gpt-5.4'),
      supportedEfforts: _offLowMediumHighXhigh,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-5.1',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => matchesTokenPrefix(m, 'gpt-5.1'),
      supportedEfforts: _offLowMediumHigh,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-5.5-plus',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => _openAiGpt55PlusPattern.hasMatch(m),
      supportedEfforts: _allSevenLevels,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-5-other',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => matchesTokenPrefix(m, 'gpt-5'),
      supportedEfforts: _minimalLowMediumHigh,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-6.1-sol',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => matchesTokenPrefix(m, 'gpt-6.1-sol'),
      supportedEfforts: _lowMediumHighXhighMax,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 272000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-6-astra-sol',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) =>
          matchesTokenPrefix(m, 'gpt-6-astra') ||
          matchesTokenPrefix(m, 'gpt-6.2-astra') ||
          matchesTokenPrefix(m, 'gpt-6.2-sol'),
      supportedEfforts: _minimalToMax,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
      defaultContextWindowTokens: 272000,
    ),
    ModelFamilySpec(
      familyId: 'openai-gpt-6-plus-future',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => _openAiReasoningModelPattern.hasMatch(m),
      supportedEfforts: _allSevenLevels,
      openAiReasoningSummaryMode: OpenAiReasoningSummaryMode.encryptedContent,
    ),
  ];

  /// Ordered Gemini 3+ reasoning model-family specifications.
  static final List<ModelFamilySpec> _geminiReasoningSpecs = <ModelFamilySpec>[
    ModelFamilySpec(
      familyId: 'gemini-3.1-pro',
      providerScope: const <LlmProviderId>{LlmProviderId.gemini},
      matchesModel: (m) => m.startsWith('gemini-3.1-pro'),
      supportedEfforts: _lowMediumHigh,
      geminiThinkingWireKind: GeminiThinkingWireKind.thinkingLevel,
      minExplicitCacheTokens: 2048,
    ),
    ModelFamilySpec(
      familyId: 'gemini-3-pro',
      providerScope: const <LlmProviderId>{LlmProviderId.gemini},
      matchesModel: (m) =>
          m.startsWith('gemini-3-pro') || m.startsWith('gemini-3.0-pro'),
      supportedEfforts: _lowHigh,
      geminiThinkingWireKind: GeminiThinkingWireKind.thinkingLevel,
      minExplicitCacheTokens: 2048,
    ),
    ModelFamilySpec(
      familyId: 'gemini-3-flash-minimal',
      providerScope: const <LlmProviderId>{LlmProviderId.gemini},
      matchesModel: (m) =>
          m.startsWith('gemini-3-flash') ||
          m.startsWith('gemini-3.0-flash') ||
          m.startsWith('gemini-3.1-flash-lite') ||
          m.startsWith('gemini-3.5-flash-lite') ||
          m.startsWith('gemini-3.6-flash'),
      supportedEfforts: _minimalLowMediumHigh,
      geminiThinkingWireKind: GeminiThinkingWireKind.thinkingLevel,
      minExplicitCacheTokens: 1024,
    ),
    ModelFamilySpec(
      familyId: 'gemini-3.8-4-lmh',
      providerScope: const <LlmProviderId>{LlmProviderId.gemini},
      matchesModel: (m) =>
          m.startsWith('gemini-3.8-flash') ||
          m.startsWith('gemini-4-carbon') ||
          m.startsWith('gemini-4-argon'),
      supportedEfforts: _lowMediumHigh,
      geminiThinkingWireKind: GeminiThinkingWireKind.thinkingLevel,
    ),
    ModelFamilySpec(
      familyId: 'gemini-4-lmhx',
      providerScope: const <LlmProviderId>{LlmProviderId.gemini},
      matchesModel: (m) =>
          m.startsWith('gemini-4-neon') || m.startsWith('gemini-4-hydrogen'),
      supportedEfforts: _lowMediumHighXhigh,
      geminiThinkingWireKind: GeminiThinkingWireKind.thinkingLevel,
    ),
    ModelFamilySpec(
      familyId: 'gemini-3-plus-generic',
      providerScope: const <LlmProviderId>{LlmProviderId.gemini},
      matchesModel: (m) => _gemini3OrNewerPattern.hasMatch(m),
      supportedEfforts: _lowMediumHigh,
      geminiThinkingWireKind: GeminiThinkingWireKind.thinkingLevel,
    ),
  ];

  /// Ordered Ollama thinking model-family specifications.
  static final List<ModelFamilySpec> _ollamaReasoningSpecs = <ModelFamilySpec>[
    ModelFamilySpec(
      familyId: 'ollama-gpt-oss',
      providerScope: const <LlmProviderId>{
        LlmProviderId.localOllama,
        LlmProviderId.ollamaCloud,
      },
      matchesModel: (m) => matchesTokenPrefix(m, 'gpt-oss'),
      supportedEfforts: _lowMediumHigh,
      ollamaThinkWireKind: OllamaThinkWireKind.levels,
      ollamaSupportsFalse: false,
    ),
    ModelFamilySpec(
      familyId: 'ollama-qwen3.8',
      providerScope: const <LlmProviderId>{
        LlmProviderId.localOllama,
        LlmProviderId.ollamaCloud,
      },
      matchesModel: (m) => matchesTokenPrefix(m, 'qwen3.8'),
      supportedEfforts: _qwen38Levels,
      ollamaThinkWireKind: OllamaThinkWireKind.levels,
      ollamaSupportsFalse: true,
    ),
    ModelFamilySpec(
      familyId: 'ollama-boolean-thinking',
      providerScope: const <LlmProviderId>{
        LlmProviderId.localOllama,
        LlmProviderId.ollamaCloud,
      },
      matchesModel: (m) =>
          matchesTokenPrefix(m, 'gemma4') ||
          matchesTokenPrefix(m, 'qwen3.5') ||
          matchesTokenPrefix(m, 'deepseek3.1'),
      ollamaThinkWireKind: OllamaThinkWireKind.booleanOnly,
      ollamaSupportsFalse: true,
    ),
    ModelFamilySpec(
      familyId: 'ollama-non-thinking',
      providerScope: const <LlmProviderId>{
        LlmProviderId.localOllama,
        LlmProviderId.ollamaCloud,
      },
      matchesModel: (m) =>
          m.startsWith('llama3') ||
          matchesTokenPrefix(m, 'mistral') ||
          matchesTokenPrefix(m, 'codellama') ||
          matchesTokenPrefix(m, 'phi3') ||
          matchesTokenPrefix(m, 'gemma2') ||
          matchesTokenPrefix(m, 'gemma3') ||
          matchesTokenPrefix(m, 'qwen2.5') ||
          m.startsWith('nomic-embed'),
      ollamaThinkWireKind: OllamaThinkWireKind.none,
      ollamaSupportsFalse: false,
    ),
  ];

  /// Ordered OpenAI static context-window specs.
  static final List<ModelFamilySpec> _openAiContextWindowSpecs =
      <ModelFamilySpec>[
    ModelFamilySpec(
      familyId: 'openai-ctx-gpt-4.1',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => m.startsWith('gpt-4.1'),
      defaultContextWindowTokens: 1047576,
    ),
    ModelFamilySpec(
      familyId: 'openai-ctx-o-series',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) =>
          m.startsWith('o1') || m.startsWith('o3') || m.startsWith('o4'),
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-ctx-gpt-5',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => m.startsWith('gpt-5'),
      defaultContextWindowTokens: 200000,
    ),
    ModelFamilySpec(
      familyId: 'openai-ctx-gpt-6',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) => m.startsWith('gpt-6'),
      defaultContextWindowTokens: 272000,
    ),
    ModelFamilySpec(
      familyId: 'openai-ctx-gpt-4o-turbo',
      providerScope: const <LlmProviderId>{LlmProviderId.openai},
      matchesModel: (m) =>
          m.startsWith('gpt-4o') || m.startsWith('gpt-4-turbo'),
      defaultContextWindowTokens: 128000,
    ),
  ];

  /// Strips an optional `models/` prefix and surrounding whitespace from a Gemini model name.
  static String cleanGeminiModelName(String modelName) {
    var clean = modelName.trim();
    if (clean.startsWith('models/')) {
      clean = clean.substring('models/'.length);
    }
    return clean;
  }

  /// Normalizes an Ollama model name by stripping registry path, digest, and tag.
  static String normalizeOllamaBaseName(String modelName) {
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
    return base;
  }

  /// Returns `true` when [value] equals [prefix] or begins with [prefix] followed by `-`, `.`, or `_`.
  static bool matchesTokenPrefix(String value, String prefix) {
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

  /// Returns `true` when [modelName] belongs to an OpenAI reasoning model family
  /// (`o1`, `o3`, `o4`, `gpt-5`, `gpt-6`, etc., case-insensitive).
  static bool isOpenAiReasoningModel(String modelName) {
    return _openAiReasoningModelPattern.hasMatch(modelName.trim());
  }

  /// Returns `true` when [modelName] is a Gemini 3 or newer model (`B-03` guard).
  static bool isGemini3OrNewer(String modelName) {
    final clean = cleanGeminiModelName(modelName);
    return _gemini3OrNewerPattern.hasMatch(clean);
  }

  /// Returns `true` if [modelId] belongs to a Decision-only model family that
  /// does not support standard chat/completion generation ([D-3002]).
  ///
  /// Dual-purpose chat + decision models such as OpenAI `gpt-6-luna` intentionally
  /// return `false` so they remain available in chat model catalogs.
  static bool isExcludedDecisionOnlyFamily(String modelId) {
    final base = normalizeOllamaBaseName(cleanGeminiModelName(modelId));
    if (base.isEmpty) {
      return false;
    }
    for (final prefix in _decisionOnlyFamilyPrefixes) {
      if (matchesTokenPrefix(base, prefix)) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` if [modelId] matches a non-chat OpenAI exclusion prefix/substring
  /// (`whisper-`, `tts-`, `-tts`, `-realtime`, `-transcribe`, `embed`, `moderation`, `dall-e`, `gpt-image`, `sora`, `babbage`, `davinci`, etc.)
  /// or a Decision-only model family ([D-3002]).
  static bool isExcludedNonChatOpenAiFamily(String modelId) {
    if (isExcludedDecisionOnlyFamily(modelId)) {
      return true;
    }
    final lower = modelId.trim().toLowerCase();
    for (final prefix in _openAiExcludedPrefixes) {
      if (lower.startsWith(prefix)) {
        return true;
      }
    }
    for (final substr in _openAiExcludedSubstrings) {
      if (lower.contains(substr)) {
        return true;
      }
    }
    return false;
  }

  /// Returns `true` if [modelId] is a non-chat embedding/rerank (or optional `:batch`) model.
  static bool isExcludedEmbeddingOrRerankFamily(
    String modelId, {
    bool excludeBatchSuffix = false,
  }) {
    final lower = modelId.trim().toLowerCase();
    if (excludeBatchSuffix && lower.endsWith(':batch')) {
      return true;
    }
    return lower.contains('embed') || lower.contains('rerank');
  }

  /// Resolves OpenAI / Gemini / Ollama static reasoning capabilities & wire mode.
  static ModelFamilySpec? lookupReasoningSpec(
    LlmProviderId provider,
    String bareModel,
  ) {
    switch (provider) {
      case LlmProviderId.openai:
        if (!isOpenAiReasoningModel(bareModel)) {
          return null;
        }
        final lower = bareModel.trim().toLowerCase();
        for (final spec in _openAiReasoningSpecs) {
          if (spec.matchesModel(lower)) {
            return spec;
          }
        }
        return null;

      case LlmProviderId.gemini:
        final clean = cleanGeminiModelName(bareModel).toLowerCase();
        if (!_gemini3OrNewerPattern.hasMatch(clean)) {
          return null;
        }
        for (final spec in _geminiReasoningSpecs) {
          if (spec.matchesModel(clean)) {
            return spec;
          }
        }
        return null;

      case LlmProviderId.localOllama:
      case LlmProviderId.ollamaCloud:
        final base = normalizeOllamaBaseName(bareModel);
        for (final spec in _ollamaReasoningSpecs) {
          if (spec.matchesModel(base)) {
            return spec;
          }
        }
        return null;

      case LlmProviderId.openRouter:
      case LlmProviderId.nousPortal:
      case LlmProviderId.opencodeGo:
      case LlmProviderId.openaiCompat:
        return null;
    }
  }

  /// Resolves static vision capability (`true`, `false`, or `null` when dynamic probe/default applies).
  static bool? lookupStaticVisionCapability(
    LlmProviderId provider,
    String bareModel,
  ) {
    final lower = bareModel.trim().toLowerCase();
    switch (provider) {
      case LlmProviderId.openai:
        if (lower.startsWith('o1-mini') ||
            lower.startsWith('o1-preview') ||
            lower.startsWith('o3-mini') ||
            lower.startsWith('gpt-3.5') ||
            lower.startsWith('babbage') ||
            lower.startsWith('davinci') ||
            lower.contains('-tts') ||
            lower.contains('-audio') ||
            lower.contains('-realtime') ||
            lower.contains('-transcribe') ||
            lower.contains('embed')) {
          return false;
        }
        if (lower.startsWith('gpt-4o') ||
            lower.startsWith('gpt-4.1') ||
            lower.startsWith('gpt-4.5') ||
            lower.startsWith('gpt-5') ||
            lower.startsWith('gpt-6') ||
            lower == 'o1' ||
            lower.startsWith('o1-') ||
            lower == 'o3' ||
            lower.startsWith('o3-') ||
            lower.startsWith('o4-mini')) {
          return true;
        }
        return null;

      case LlmProviderId.gemini:
        final clean = cleanGeminiModelName(lower);
        if (clean.contains('-tts') ||
            clean.startsWith('lyria-') ||
            clean.startsWith('text-embedding-') ||
            clean.startsWith('embedding-') ||
            clean == 'aqa') {
          return false;
        }
        if (clean.startsWith('gemini-1.5-') ||
            clean.startsWith('gemini-2.') ||
            clean.startsWith('gemini-3') ||
            clean.startsWith('gemini-4') ||
            clean.startsWith('gemini-decision-')) {
          return true;
        }
        return null;

      case LlmProviderId.openRouter:
      case LlmProviderId.nousPortal:
      case LlmProviderId.opencodeGo:
      case LlmProviderId.openaiCompat:
      case LlmProviderId.localOllama:
      case LlmProviderId.ollamaCloud:
        if (lower.contains('embed')) {
          return false;
        }
        return null;
    }
  }

  /// Resolves OpenAI static fallback context window
  /// (`gpt-4.1` -> 1047576, `gpt-6` -> 272000, `o1/o3/o4/gpt-5` -> 200000, `gpt-4o/4-turbo` -> 128000).
  static int? lookupStaticContextWindow(
    LlmProviderId provider,
    String bareModel,
  ) {
    if (provider != LlmProviderId.openai) {
      return null;
    }
    final lower = bareModel.trim().toLowerCase();
    for (final spec in _openAiContextWindowSpecs) {
      if (spec.matchesModel(lower)) {
        return spec.defaultContextWindowTokens;
      }
    }
    return null;
  }

  /// Resolves Gemini minimum explicit cache tokens (`flash` -> 1024, `pro`/default -> 2048).
  static int lookupGeminiMinCacheTokens(String bareModel) {
    final clean = cleanGeminiModelName(bareModel).toLowerCase();
    if (clean.contains('flash')) {
      return 1024;
    }
    if (clean.contains('pro')) {
      return 2048;
    }
    return 2048;
  }

  /// Resolves whether a gateway model (`anthropic/*`, explicit `qwen/*` prefixes) accepts top-level `cache_control`.
  static bool supportsGatewayTopLevelCacheControl(String rawOrBareModel) {
    final normalized = rawOrBareModel.trim().toLowerCase();
    if (normalized.isEmpty) {
      return false;
    }
    if (normalized.startsWith('anthropic/')) {
      return true;
    }
    return _explicitGatewayQwenPrefixes.any(
      (prefix) =>
          normalized == prefix ||
          normalized.startsWith('$prefix-') ||
          normalized.startsWith('$prefix:') ||
          normalized.startsWith('$prefix.'),
    );
  }
}
