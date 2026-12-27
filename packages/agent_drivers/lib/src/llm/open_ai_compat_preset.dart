import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'context_window_resolver.dart';
import 'gateway_cache_policy.dart';
import 'llm_env_loader.dart';
import 'llm_provider_strategy.dart';
import 'local_openai_compat_driver.dart';
import 'model_catalog_service.dart';
import 'model_family_catalog.dart';
import 'models_config.dart';
import 'nous_portal_driver.dart';
import 'ollama_metadata_client.dart';
import 'open_ai_compat_driver.dart';
import 'opencode_go_driver.dart';
import 'provider_endpoint_registry.dart';

/// Shared reasoning echo-back helpers for OpenAI-compatible drivers ([D-3202]).
abstract final class OpenAiCompatPresetCodec {
  /// Builds the structured `rawReasoningDetails` map persisted on assistant turns.
  static Object? buildRawReasoningDetails({
    required List<dynamic> collectedReasoningDetails,
    required Object? singleReasoningDetails,
    required StringBuffer thoughtBuffer,
  }) {
    final hasThought = thoughtBuffer.isNotEmpty;
    final hasDetails =
        collectedReasoningDetails.isNotEmpty || singleReasoningDetails != null;
    if (!hasThought && !hasDetails) {
      return null;
    }
    return Map<String, dynamic>.unmodifiable(<String, dynamic>{
      if (hasThought) 'reasoning_content': thoughtBuffer.toString(),
      if (collectedReasoningDetails.isNotEmpty)
        'reasoning_details':
            List<dynamic>.unmodifiable(collectedReasoningDetails)
      else
        'reasoning_details': ?singleReasoningDetails,
    });
  }

  /// Injects persisted `reasoning_content` / `reasoning_details` back into
  /// assistant messages for same-model continuation turns.
  static void applyReasoningEcho(
    List<Map<String, dynamic>> encoded,
    List<ProjectedMessage> messages,
  ) {
    for (var i = 0; i < messages.length && i < encoded.length; i++) {
      final msg = messages[i];
      if (msg.role != ProjectedRole.assistant ||
          msg.rawReasoningDetails == null) {
        continue;
      }
      final raw = msg.rawReasoningDetails;
      if (raw is Map) {
        final reasoningContent = raw['reasoning_content'];
        if (reasoningContent is String && reasoningContent.isNotEmpty) {
          encoded[i]['reasoning_content'] = reasoningContent;
        }
        final reasoningDetails = raw['reasoning_details'];
        if (reasoningDetails != null) {
          encoded[i]['reasoning_details'] = reasoningDetails;
        }
      } else if (raw is String && raw.isNotEmpty) {
        encoded[i]['reasoning_content'] = raw;
      } else if (raw is List) {
        encoded[i]['reasoning_details'] = raw;
      }
    }
  }
}

/// Declarative capability and wire preset for built-in and dynamic OpenAI-compatible
/// providers (`nous-portal`, `opencode-go`, `openai-compat`, and dynamic plugins) ([D-3202]).
final class OpenAiCompatProviderPreset {
  const OpenAiCompatProviderPreset({
    required this.providerId,
    required this.displayName,
    this.defaultBaseUrl,
    this.baseUrlEnvVar,
    this.apiKeyEnvVars = const <String>[],
    this.requiresApiKey = false,
    this.isLocal = true,
    this.sessionHeaderName,
    this.includeSessionIdInBody = false,
    this.enableGatewayCacheControl = false,
    this.echoReasoningContent = false,
    this.excludeBatchSuffixInCatalog = false,
    this.includeModelDisplayNameInCatalog = false,
    this.useOpenCodeGoEndpoints = false,
    this.normalizeLoopback = true,
    this.supportsDecisions = true,
  });

  final LlmProviderId providerId;
  final String displayName;
  final String? defaultBaseUrl;
  final String? baseUrlEnvVar;
  final List<String> apiKeyEnvVars;
  final bool requiresApiKey;
  final bool isLocal;
  final String? sessionHeaderName;
  final bool includeSessionIdInBody;
  final bool enableGatewayCacheControl;
  final bool echoReasoningContent;
  final bool excludeBatchSuffixInCatalog;
  final bool includeModelDisplayNameInCatalog;
  final bool useOpenCodeGoEndpoints;
  final bool normalizeLoopback;
  final bool supportsDecisions;

  /// Primary API key environment variable name, if any.
  String? get primaryApiKeyEnvVar =>
      apiKeyEnvVars.isEmpty ? null : apiKeyEnvVars.first;

  /// Built-in preset for `nous-portal`.
  static const OpenAiCompatProviderPreset nousPortal =
      OpenAiCompatProviderPreset(
    providerId: LlmProviderId.nousPortal,
    displayName: 'Nous Portal',
    defaultBaseUrl: ProviderEndpointRegistry.defaultNousPortalBaseUrl,
    baseUrlEnvVar: 'NOUS_BASE_URL',
    apiKeyEnvVars: <String>['NOUS_API_KEY'],
    requiresApiKey: true,
    isLocal: false,
    sessionHeaderName: 'x-session-id',
    includeSessionIdInBody: true,
    enableGatewayCacheControl: true,
    echoReasoningContent: true,
    excludeBatchSuffixInCatalog: true,
    includeModelDisplayNameInCatalog: false,
    useOpenCodeGoEndpoints: false,
    normalizeLoopback: false,
    supportsDecisions: false,
  );

  /// Built-in preset for `opencode-go`.
  static const OpenAiCompatProviderPreset opencodeGo =
      OpenAiCompatProviderPreset(
    providerId: LlmProviderId.opencodeGo,
    displayName: 'OpenCode Go',
    defaultBaseUrl: ProviderEndpointRegistry.defaultOpenCodeGoBaseUrl,
    baseUrlEnvVar: 'OPENCODE_GO_BASE_URL',
    apiKeyEnvVars: <String>['OPENCODE_API_KEY', 'OPENCODE_GO_API_KEY'],
    requiresApiKey: true,
    isLocal: false,
    sessionHeaderName: 'x-opencode-session',
    includeSessionIdInBody: false,
    enableGatewayCacheControl: false,
    echoReasoningContent: true,
    excludeBatchSuffixInCatalog: false,
    includeModelDisplayNameInCatalog: true,
    useOpenCodeGoEndpoints: true,
    normalizeLoopback: false,
    supportsDecisions: false,
  );

  /// Built-in preset for `openai-compat`.
  static const OpenAiCompatProviderPreset openaiCompat =
      OpenAiCompatProviderPreset(
    providerId: LlmProviderId.openaiCompat,
    displayName: 'OpenAI-Compatible',
    defaultBaseUrl: null,
    baseUrlEnvVar: 'OPENAI_COMPAT_BASE_URL',
    apiKeyEnvVars: <String>['OPENAI_COMPAT_API_KEY'],
    requiresApiKey: false,
    isLocal: true,
    sessionHeaderName: null,
    includeSessionIdInBody: false,
    enableGatewayCacheControl: false,
    echoReasoningContent: false,
    excludeBatchSuffixInCatalog: false,
    includeModelDisplayNameInCatalog: false,
    useOpenCodeGoEndpoints: false,
    normalizeLoopback: true,
    supportsDecisions: true,
  );

  /// Unmodifiable table of the 3 built-in OpenAI-Compatible presets ([D-3202]).
  static final Map<LlmProviderId, OpenAiCompatProviderPreset> builtinPresets =
      Map<LlmProviderId, OpenAiCompatProviderPreset>.unmodifiable(
    <LlmProviderId, OpenAiCompatProviderPreset>{
      LlmProviderId.nousPortal: nousPortal,
      LlmProviderId.opencodeGo: opencodeGo,
      LlmProviderId.openaiCompat: openaiCompat,
    },
  );

  /// Creates a preset for a dynamically declared `type: "openai-compat"` provider ([D-3202]).
  factory OpenAiCompatProviderPreset.forDynamicProvider(
    ProviderModelsConfig cfg,
  ) {
    return OpenAiCompatProviderPreset(
      providerId: cfg.provider,
      displayName: 'OpenAI-Compatible (${cfg.provider.id})',
      defaultBaseUrl: cfg.baseUrl,
      baseUrlEnvVar: null,
      apiKeyEnvVars: cfg.apiKeyEnv != null
          ? <String>[cfg.apiKeyEnv!]
          : const <String>[],
      requiresApiKey: cfg.apiKeyEnv != null,
      isLocal: cfg.isLocal,
      sessionHeaderName: null,
      includeSessionIdInBody: false,
      enableGatewayCacheControl: false,
      echoReasoningContent: cfg.echoReasoningContent,
      excludeBatchSuffixInCatalog: false,
      includeModelDisplayNameInCatalog: false,
      useOpenCodeGoEndpoints: false,
      normalizeLoopback: cfg.isLocal,
      supportsDecisions: true,
    );
  }

  /// Normalizes [rawBaseUrl] to this preset's `/chat/completions` endpoint URI.
  Uri normalizeChatUri(String rawBaseUrl) {
    if (useOpenCodeGoEndpoints) {
      return ProviderEndpointRegistry.normalizeOpenCodeGoChatUri(rawBaseUrl);
    }
    if (providerId == LlmProviderId.nousPortal) {
      return ProviderEndpointRegistry.normalizeNousPortalChatUri(rawBaseUrl);
    }
    return ProviderEndpointRegistry.normalizeOpenAiCompatChatUri(
      rawBaseUrl,
      normalizeLoopback: normalizeLoopback,
      providerLabel: providerId.id,
    );
  }

  /// Normalizes [rawBaseUrl] to this preset's `/models` catalog endpoint URI.
  Uri normalizeCatalogUri(String rawBaseUrl) {
    if (useOpenCodeGoEndpoints) {
      return ProviderEndpointRegistry.normalizeOpenCodeGoModelsUri(rawBaseUrl);
    }
    return ProviderEndpointRegistry.normalizeV1ModelsUri(
      rawBaseUrl,
      defaultApiPrefix: '/v1',
      defaultScheme: isLocal ? 'http' : 'https',
      normalizeLoopback: normalizeLoopback,
    );
  }
}

/// Generic preset-driven OpenAI-compatible Chat Completions driver ([D-3202]).
class PresetOpenAiCompatDriver extends OpenAiCompatDriver {
  PresetOpenAiCompatDriver({
    required this.preset,
    super.baseUrl,
    super.apiKey,
    super.envLoader,
    super.redactor,
    super.httpClient,
    super.requestTimeout,
  });

  final OpenAiCompatProviderPreset preset;

  @override
  LlmProviderId get providerId => preset.providerId;

  @override
  String get providerDisplayName => preset.displayName;

  @override
  String? get apiKeyEnvVarName => preset.primaryApiKeyEnvVar;

  @override
  bool get requiresApiKey => preset.requiresApiKey;

  @override
  SyscallResult<String?> resolveApiKey() {
    final key = ProviderEndpointRegistry.resolveApiKey(
      providerId,
      explicitApiKey: explicitApiKey,
      envLoader: envLoader,
      redactor: redactor,
      overrideEnvVars: preset.apiKeyEnvVars,
    );
    if (key == null && requiresApiKey) {
      final envName = apiKeyEnvVarName ?? 'API_KEY';
      return SyscallResult<String?>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'MISSING_API_KEY',
          message: '$envName is not configured for ${providerId.id}.',
          recoverable: true,
          hint: 'Set $envName in environment or .agent_os/.env.',
        ),
      );
    }
    return SyscallResult<String?>.success(key);
  }

  @override
  Uri resolveEndpoint() {
    final String raw;
    if (preset.providerId.isBuiltin) {
      raw = ProviderEndpointRegistry.resolveRawBaseUrl(
            preset.providerId,
            explicitBaseUrl: explicitBaseUrl,
            envLoader: envLoader,
          ) ??
          preset.defaultBaseUrl ??
          '';
    } else {
      final explicit = explicitBaseUrl?.trim();
      raw = (explicit != null && explicit.isNotEmpty)
          ? explicit
          : (preset.defaultBaseUrl ?? '');
    }
    return preset.normalizeChatUri(raw);
  }

  @override
  Map<String, String> buildHeaders(
    LlmChatRequest request, {
    String? apiKey,
  }) {
    final headers = super.buildHeaders(request, apiKey: apiKey);
    final headerName = preset.sessionHeaderName;
    final sessionUuid = request.sessionUuid.trim();
    if (headerName != null && sessionUuid.isNotEmpty) {
      headers[headerName] = sessionUuid;
    }
    return headers;
  }

  @override
  Map<String, dynamic> buildRequestBody(LlmChatRequest request) {
    final body = super.buildRequestBody(request);
    final sessionUuid = request.sessionUuid.trim();
    if (preset.includeSessionIdInBody && sessionUuid.isNotEmpty) {
      body['session_id'] = sessionUuid;
    }
    if (preset.enableGatewayCacheControl &&
        GatewayExplicitCachePolicy.supportsTopLevelCacheControl(
          request.model.modelName,
        )) {
      body['cache_control'] = GatewayExplicitCachePolicy.ephemeralCacheControl;
    }
    return body;
  }

  @override
  Object? buildRawReasoningDetails({
    required List<dynamic> collectedReasoningDetails,
    required Object? singleReasoningDetails,
    required StringBuffer thoughtBuffer,
  }) {
    if (preset.echoReasoningContent) {
      return OpenAiCompatPresetCodec.buildRawReasoningDetails(
        collectedReasoningDetails: collectedReasoningDetails,
        singleReasoningDetails: singleReasoningDetails,
        thoughtBuffer: thoughtBuffer,
      );
    }
    return super.buildRawReasoningDetails(
      collectedReasoningDetails: collectedReasoningDetails,
      singleReasoningDetails: singleReasoningDetails,
      thoughtBuffer: thoughtBuffer,
    );
  }

  @override
  List<Map<String, dynamic>> buildMessages(LlmChatRequest request) {
    final encoded = super.buildMessages(request);
    if (preset.echoReasoningContent) {
      OpenAiCompatPresetCodec.applyReasoningEcho(
        encoded,
        request.prompt.messages,
      );
    }
    return encoded;
  }
}

/// Unified [LlmProviderStrategy] for built-in (`nous-portal`, `opencode-go`,
/// `openai-compat`) and dynamic OpenAI-compatible providers ([D-3202]).
class OpenAiCompatProviderStrategy extends LlmProviderStrategy {
  const OpenAiCompatProviderStrategy({required this.preset});

  final OpenAiCompatProviderPreset preset;

  @override
  LlmProviderId get providerId => preset.providerId;

  @override
  bool get usesLocalTimeout => preset.isLocal;

  @override
  String? resolveEffectiveBaseUrl({
    LlmEnvLoader? envLoader,
    Map<String, String>? processEnvironment,
    ProviderBaseUrlOverrides overrides = const ProviderBaseUrlOverrides(),
    String? configBaseUrl,
    bool configBeforeEnv = false,
  }) {
    if (!preset.providerId.isBuiltin) {
      final explicit = overrides.forProvider(preset.providerId)?.trim();
      if (explicit != null && explicit.isNotEmpty) {
        return explicit;
      }
      final cfg = configBaseUrl?.trim();
      if (cfg != null && cfg.isNotEmpty) {
        return cfg;
      }
      return preset.defaultBaseUrl;
    }
    return super.resolveEffectiveBaseUrl(
      envLoader: envLoader,
      processEnvironment: processEnvironment,
      overrides: overrides,
      configBaseUrl: configBaseUrl,
      configBeforeEnv: configBeforeEnv,
    );
  }

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return preset.normalizeCatalogUri(rawBaseUrl);
  }

  @override
  ({Uri uri, Map<String, String> headers}) buildCatalogRequest({
    required ModelPolicy policy,
    required SecretRedactor redactor,
    ProviderBaseUrlOverrides overrides = const ProviderBaseUrlOverrides(),
  }) {
    if (preset.providerId == LlmProviderId.openaiCompat) {
      final raw = overrides.forProvider(LlmProviderId.openaiCompat) ??
          policy.resolveOpenAiCompatBaseUrl();
      if (raw == null || raw.trim().isEmpty) {
        throw StateError('openai-compat baseUrl is not configured.');
      }
      return (
        uri: normalizeModelsCatalogUri(raw),
        headers: buildCatalogHeaders(policy: policy, redactor: redactor),
      );
    }
    if (!preset.providerId.isBuiltin) {
      final raw = overrides.forProvider(preset.providerId) ??
          policy.resolveProviderBaseUrl(preset.providerId) ??
          preset.defaultBaseUrl;
      if (raw == null || raw.trim().isEmpty) {
        throw StateError('${preset.providerId.id} baseUrl is not configured.');
      }
      return (
        uri: normalizeModelsCatalogUri(raw),
        headers: buildCatalogHeaders(policy: policy, redactor: redactor),
      );
    }
    return super.buildCatalogRequest(
      policy: policy,
      redactor: redactor,
      overrides: overrides,
    );
  }

  @override
  Map<String, String> buildCatalogHeaders({
    required ModelPolicy policy,
    required SecretRedactor redactor,
  }) {
    final headers = <String, String>{
      'Accept': 'application/json',
    };
    final key = ProviderEndpointRegistry.resolveApiKey(
      providerId,
      envLoader: policy.envLoader,
      redactor: redactor,
      overrideEnvVars: preset.apiKeyEnvVars,
    );
    if (key != null) {
      headers['Authorization'] = 'Bearer $key';
    }
    return headers;
  }

  @override
  List<ModelCatalogEntry> parseCatalogResponse(Map<dynamic, dynamic> json) {
    final rawData = json['data'];
    if (rawData is! List) {
      return const <ModelCatalogEntry>[];
    }
    final entries = <ModelCatalogEntry>[];
    for (final item in rawData) {
      if (item is! Map) {
        continue;
      }
      final id = item['id']?.toString().trim() ?? '';
      if (id.isEmpty) {
        continue;
      }
      if (preset.excludeBatchSuffixInCatalog &&
          id.toLowerCase().endsWith(':batch')) {
        continue;
      }
      final arch = item['architecture'];
      if (arch is Map && arch['output_modalities'] is List) {
        final modalities = arch['output_modalities'] as List;
        if (!modalities.contains('text')) {
          continue;
        }
      } else if (ModelFamilyCatalog.isExcludedEmbeddingOrRerankFamily(id) ||
          ModelFamilyCatalog.isExcludedDecisionOnlyFamily(id)) {
        continue;
      }
      final bool? supportsVision =
          (arch is Map && arch['input_modalities'] is List)
              ? (arch['input_modalities'] as List).contains('image')
              : null;
      final name = preset.includeModelDisplayNameInCatalog
          ? item['name']?.toString().trim()
          : null;
      entries.add(
        ModelCatalogEntry(
          id: '${providerId.id}/$id',
          provider: providerId,
          modelName: id,
          displayName: (name != null && name.isNotEmpty)
              ? '${providerId.id}/$id ($name)'
              : '${providerId.id}/$id',
          description: 'Fetched from ${providerId.id}',
          supportsVision: supportsVision,
        ),
      );
    }
    return entries;
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) {
    return switch (providerId) {
      LlmProviderId.nousPortal => config.defaultNousPortalFallback,
      LlmProviderId.opencodeGo => config.defaultOpenCodeGoFallback,
      LlmProviderId.openaiCompat => config.defaultOpenAiCompatFallback,
      _ => preset.isLocal
          ? config.defaultOpenAiCompatFallback
          : config.defaultCloudFallback,
    };
  }

  @override
  LlmDriver createDefaultDriver({
    String? baseUrl,
    required LlmEnvLoader envLoader,
    required SecretRedactor redactor,
    http.Client? httpClient,
    OllamaMetadataClient? ollamaMetadataClient,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
  }) {
    if (providerId == LlmProviderId.nousPortal) {
      return NousPortalDriver(
        baseUrl: baseUrl,
        envLoader: envLoader,
        redactor: redactor,
        httpClient: httpClient,
        requestTimeout: requestTimeout,
      );
    }
    if (providerId == LlmProviderId.opencodeGo) {
      return OpenCodeGoDriver(
        baseUrl: baseUrl,
        envLoader: envLoader,
        redactor: redactor,
        httpClient: httpClient,
        requestTimeout: requestTimeout,
      );
    }
    if (providerId == LlmProviderId.openaiCompat) {
      return LocalOpenAiCompatDriver(
        baseUrl: baseUrl,
        envLoader: envLoader,
        redactor: redactor,
        httpClient: httpClient,
        requestTimeout: requestTimeout,
      );
    }
    return PresetOpenAiCompatDriver(
      preset: preset,
      baseUrl: baseUrl ?? preset.defaultBaseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }
}
