import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'context_window_resolver.dart';
import 'gemini_driver.dart';
import 'llm_env_loader.dart';
import 'local_openai_compat_driver.dart';
import 'model_catalog_service.dart';
import 'model_family_catalog.dart';
import 'models_config.dart';
import 'nous_portal_driver.dart';
import 'ollama_driver.dart';
import 'ollama_metadata_client.dart';
import 'openai_driver.dart';
import 'opencode_go_driver.dart';
import 'openrouter_driver.dart';
import 'provider_endpoint_registry.dart';

/// Bundles optional per-provider base URL overrides while preserving legacy named parameters ([D-1907]).
final class ProviderBaseUrlOverrides {
  const ProviderBaseUrlOverrides({
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.ollamaCloudBaseUrl,
    this.localOllamaBaseUrl,
    this.openAiCompatBaseUrl,
    this.nousPortalBaseUrl,
    this.openCodeGoBaseUrl,
  });

  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? localOllamaBaseUrl;
  final String? openAiCompatBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openCodeGoBaseUrl;

  /// Returns the explicit base URL override for [provider], if configured.
  String? forProvider(LlmProviderId provider) {
    return switch (provider) {
      LlmProviderId.openRouter => openRouterBaseUrl,
      LlmProviderId.openai => openAiBaseUrl,
      LlmProviderId.gemini => geminiBaseUrl,
      LlmProviderId.ollamaCloud => ollamaCloudBaseUrl,
      LlmProviderId.localOllama => localOllamaBaseUrl,
      LlmProviderId.openaiCompat => openAiCompatBaseUrl,
      LlmProviderId.nousPortal => nousPortalBaseUrl,
      LlmProviderId.opencodeGo => openCodeGoBaseUrl,
    };
  }
}

/// Encapsulates per-provider endpoint defaults, concurrency, catalog request/parsing,
/// context-window fallback, and default driver construction ([D-1907]).
abstract class LlmProviderStrategy {
  const LlmProviderStrategy();

  LlmProviderId get providerId;

  ProviderEndpointSpec get endpointSpec =>
      ProviderEndpointRegistry.specFor(providerId);

  /// Default max concurrency (`1` for `localOllama` & `openaiCompat`; `4` for cloud providers).
  int get defaultMaxConcurrency => usesLocalTimeout ? 1 : 4;

  /// Whether this provider uses local timeouts (`true` for `localOllama` & `openaiCompat`).
  bool get usesLocalTimeout;

  /// Resolves the raw effective base URL string for this provider.
  String? resolveEffectiveBaseUrl({
    LlmEnvLoader? envLoader,
    Map<String, String>? processEnvironment,
    ProviderBaseUrlOverrides overrides = const ProviderBaseUrlOverrides(),
    String? configBaseUrl,
    bool configBeforeEnv = false,
  }) {
    return ProviderEndpointRegistry.resolveRawBaseUrl(
      providerId,
      explicitBaseUrl: overrides.forProvider(providerId),
      configBaseUrl: configBaseUrl,
      configBeforeEnv: configBeforeEnv,
      envLoader: envLoader,
      processEnvironment: processEnvironment,
    );
  }

  /// Normalizes [rawBaseUrl] into the provider's model-catalog endpoint URI.
  Uri normalizeModelsCatalogUri(String rawBaseUrl);

  /// Builds request URI and HTTP headers for `ModelCatalogService`.
  ({Uri uri, Map<String, String> headers}) buildCatalogRequest({
    required ModelPolicy policy,
    required SecretRedactor redactor,
    ProviderBaseUrlOverrides overrides = const ProviderBaseUrlOverrides(),
  }) {
    final raw = resolveEffectiveBaseUrl(
      envLoader: policy.envLoader,
      overrides: overrides,
      configBaseUrl: policy.configFor(providerId).baseUrl,
      configBeforeEnv: true,
    );
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('${providerId.id} baseUrl is not configured.');
    }
    return (
      uri: normalizeModelsCatalogUri(raw),
      headers: buildCatalogHeaders(policy: policy, redactor: redactor),
    );
  }

  /// Builds HTTP headers for model catalog requests.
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
    );
    if (key != null) {
      headers['Authorization'] = 'Bearer $key';
    }
    return headers;
  }

  /// Parses provider-specific catalog JSON into [ModelCatalogEntry] items.
  List<ModelCatalogEntry> parseCatalogResponse(Map<dynamic, dynamic> json);

  /// Returns the default conservative context-window fallback for this provider.
  int defaultContextFallback(ContextWindowConfig config);

  /// Creates the default [LlmDriver] for this provider.
  LlmDriver createDefaultDriver({
    String? baseUrl,
    required LlmEnvLoader envLoader,
    required SecretRedactor redactor,
    http.Client? httpClient,
    OllamaMetadataClient? ollamaMetadataClient,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
  });
}

abstract class _OllamaBaseStrategy extends LlmProviderStrategy {
  const _OllamaBaseStrategy();

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeOllamaEndpoint(
      rawBaseUrl,
      '/api/tags',
    );
  }

  @override
  List<ModelCatalogEntry> parseCatalogResponse(Map<dynamic, dynamic> json) {
    final rawModels = json['models'];
    if (rawModels is! List) {
      return const <ModelCatalogEntry>[];
    }
    final entries = <ModelCatalogEntry>[];
    for (final item in rawModels) {
      if (item is! Map) {
        continue;
      }
      final rawName = (item['name'] ?? item['model'])?.toString().trim() ?? '';
      if (rawName.isEmpty) {
        continue;
      }
      final capabilities = item['capabilities'];
      bool? supportsVision;
      if (capabilities is List) {
        if (!capabilities.contains('completion')) {
          continue;
        }
        supportsVision = capabilities.contains('vision');
      } else if (rawName.toLowerCase().contains('embed') ||
          ModelFamilyCatalog.isExcludedDecisionOnlyFamily(rawName)) {
        continue;
      }
      entries.add(
        ModelCatalogEntry(
          id: '${providerId.id}/$rawName',
          provider: providerId,
          modelName: rawName,
          displayName: '${providerId.id}/$rawName',
          description: 'Fetched from ${providerId.id}',
          supportsVision: supportsVision,
        ),
      );
    }
    return entries;
  }
}

final class _LocalOllamaStrategy extends _OllamaBaseStrategy {
  const _LocalOllamaStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  bool get usesLocalTimeout => true;

  @override
  Map<String, String> buildCatalogHeaders({
    required ModelPolicy policy,
    required SecretRedactor redactor,
  }) {
    return <String, String>{'Accept': 'application/json'};
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultLocalFallback;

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
    return OllamaDriver.local(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      metadataClient: ollamaMetadataClient,
      keepAlive: keepAlive,
      requestTimeout: requestTimeout,
    );
  }
}

final class _OllamaCloudStrategy extends _OllamaBaseStrategy {
  const _OllamaCloudStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.ollamaCloud;

  @override
  bool get usesLocalTimeout => false;

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultCloudFallback;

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
    return OllamaDriver.cloud(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      metadataClient: ollamaMetadataClient,
      keepAlive: keepAlive,
      requestTimeout: requestTimeout,
    );
  }
}

final class _OpenRouterStrategy extends LlmProviderStrategy {
  const _OpenRouterStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.openRouter;

  @override
  bool get usesLocalTimeout => false;

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeV1ModelsUri(
      rawBaseUrl,
      defaultApiPrefix: '/api/v1',
      defaultScheme: 'https',
    );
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
      final arch = item['architecture'];
      if (arch is Map && arch['output_modalities'] is List) {
        final modalities = arch['output_modalities'] as List;
        if (!modalities.contains('text')) {
          continue;
        }
      } else if (ModelFamilyCatalog.isExcludedDecisionOnlyFamily(id)) {
        continue;
      }
      final bool? supportsVision =
          (arch is Map && arch['input_modalities'] is List)
              ? (arch['input_modalities'] as List).contains('image')
              : null;
      final name = item['name']?.toString().trim();
      entries.add(
        ModelCatalogEntry(
          id: '${LlmProviderId.openRouter.id}/$id',
          provider: LlmProviderId.openRouter,
          modelName: id,
          displayName: (name != null && name.isNotEmpty)
              ? '${LlmProviderId.openRouter.id}/$id ($name)'
              : '${LlmProviderId.openRouter.id}/$id',
          description: 'Fetched from openrouter',
          supportsVision: supportsVision,
        ),
      );
    }
    return entries;
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultOpenRouterFallback;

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
    return OpenRouterDriver(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }
}

final class _OpenAiStrategy extends LlmProviderStrategy {
  const _OpenAiStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.openai;

  @override
  bool get usesLocalTimeout => false;

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeV1ModelsUri(
      rawBaseUrl,
      defaultApiPrefix: '/v1',
      defaultScheme: 'https',
    );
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
      if (id.isEmpty || ModelFamilyCatalog.isExcludedNonChatOpenAiFamily(id)) {
        continue;
      }
      entries.add(
        ModelCatalogEntry(
          id: '${LlmProviderId.openai.id}/$id',
          provider: LlmProviderId.openai,
          modelName: id,
          displayName: '${LlmProviderId.openai.id}/$id',
          description: 'Fetched from openai',
        ),
      );
    }
    return entries;
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultOpenAiFallback;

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
    return OpenAiDriver(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }
}

final class _GeminiStrategy extends LlmProviderStrategy {
  const _GeminiStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.gemini;

  @override
  bool get usesLocalTimeout => false;

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeGeminiModelsUri(rawBaseUrl);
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
    );
    if (key != null) {
      headers['x-goog-api-key'] = key;
    }
    return headers;
  }

  @override
  List<ModelCatalogEntry> parseCatalogResponse(Map<dynamic, dynamic> json) {
    final rawModels = json['models'];
    if (rawModels is! List) {
      return const <ModelCatalogEntry>[];
    }
    final entries = <ModelCatalogEntry>[];
    for (final item in rawModels) {
      if (item is! Map) {
        continue;
      }
      final methods = item['supportedGenerationMethods'];
      if (methods is! List || !methods.contains('generateContent')) {
        continue;
      }
      final rawName =
          ModelFamilyCatalog.cleanGeminiModelName(item['name']?.toString() ?? '')
              .trim();
      if (rawName.isEmpty) {
        continue;
      }
      final display = item['displayName']?.toString().trim();
      entries.add(
        ModelCatalogEntry(
          id: '${LlmProviderId.gemini.id}/$rawName',
          provider: LlmProviderId.gemini,
          modelName: rawName,
          displayName: (display != null && display.isNotEmpty)
              ? '${LlmProviderId.gemini.id}/$rawName ($display)'
              : '${LlmProviderId.gemini.id}/$rawName',
          description: 'Fetched from gemini',
        ),
      );
    }
    return entries;
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultGeminiFallback;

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
    return GeminiDriver(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }
}

final class _NousPortalStrategy extends LlmProviderStrategy {
  const _NousPortalStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.nousPortal;

  @override
  bool get usesLocalTimeout => false;

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeV1ModelsUri(
      rawBaseUrl,
      defaultApiPrefix: '/v1',
      defaultScheme: 'https',
    );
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
      final lower = id.toLowerCase();
      if (lower.endsWith(':batch')) {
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
      entries.add(
        ModelCatalogEntry(
          id: '${LlmProviderId.nousPortal.id}/$id',
          provider: LlmProviderId.nousPortal,
          modelName: id,
          displayName: '${LlmProviderId.nousPortal.id}/$id',
          description: 'Fetched from nous-portal',
          supportsVision: supportsVision,
        ),
      );
    }
    return entries;
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultNousPortalFallback;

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
    return NousPortalDriver(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }
}

final class _OpenCodeGoStrategy extends LlmProviderStrategy {
  const _OpenCodeGoStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.opencodeGo;

  @override
  bool get usesLocalTimeout => false;

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeOpenCodeGoModelsUri(rawBaseUrl);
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
      final name = item['name']?.toString().trim();
      entries.add(
        ModelCatalogEntry(
          id: '${LlmProviderId.opencodeGo.id}/$id',
          provider: LlmProviderId.opencodeGo,
          modelName: id,
          displayName: (name != null && name.isNotEmpty)
              ? '${LlmProviderId.opencodeGo.id}/$id ($name)'
              : '${LlmProviderId.opencodeGo.id}/$id',
          description: 'Fetched from opencode-go',
          supportsVision: supportsVision,
        ),
      );
    }
    return entries;
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultOpenCodeGoFallback;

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
    return OpenCodeGoDriver(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }
}

final class _OpenAiCompatStrategy extends LlmProviderStrategy {
  const _OpenAiCompatStrategy();

  @override
  LlmProviderId get providerId => LlmProviderId.openaiCompat;

  @override
  bool get usesLocalTimeout => true;

  @override
  Uri normalizeModelsCatalogUri(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeV1ModelsUri(
      rawBaseUrl,
      defaultApiPrefix: '/v1',
      defaultScheme: 'http',
      normalizeLoopback: true,
    );
  }

  @override
  ({Uri uri, Map<String, String> headers}) buildCatalogRequest({
    required ModelPolicy policy,
    required SecretRedactor redactor,
    ProviderBaseUrlOverrides overrides = const ProviderBaseUrlOverrides(),
  }) {
    final raw =
        overrides.openAiCompatBaseUrl ?? policy.resolveOpenAiCompatBaseUrl();
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('openai-compat baseUrl is not configured.');
    }
    return (
      uri: normalizeModelsCatalogUri(raw),
      headers: buildCatalogHeaders(policy: policy, redactor: redactor),
    );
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
      if (id.isEmpty ||
          ModelFamilyCatalog.isExcludedEmbeddingOrRerankFamily(id) ||
          ModelFamilyCatalog.isExcludedDecisionOnlyFamily(id)) {
        continue;
      }
      entries.add(
        ModelCatalogEntry(
          id: '${LlmProviderId.openaiCompat.id}/$id',
          provider: LlmProviderId.openaiCompat,
          modelName: id,
          displayName: '${LlmProviderId.openaiCompat.id}/$id',
          description: 'Fetched from openai-compat',
        ),
      );
    }
    return entries;
  }

  @override
  int defaultContextFallback(ContextWindowConfig config) =>
      config.defaultOpenAiCompatFallback;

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
    return LocalOpenAiCompatDriver(
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      requestTimeout: requestTimeout,
    );
  }
}

/// Central registry mapping each [LlmProviderId] to its [LlmProviderStrategy] ([D-1907]).
abstract final class LlmProviderRegistry {
  static const Map<LlmProviderId, LlmProviderStrategy> _strategies =
      <LlmProviderId, LlmProviderStrategy>{
    LlmProviderId.localOllama: _LocalOllamaStrategy(),
    LlmProviderId.ollamaCloud: _OllamaCloudStrategy(),
    LlmProviderId.openRouter: _OpenRouterStrategy(),
    LlmProviderId.openai: _OpenAiStrategy(),
    LlmProviderId.gemini: _GeminiStrategy(),
    LlmProviderId.nousPortal: _NousPortalStrategy(),
    LlmProviderId.opencodeGo: _OpenCodeGoStrategy(),
    LlmProviderId.openaiCompat: _OpenAiCompatStrategy(),
  };

  /// Returns the strategy for [id].
  static LlmProviderStrategy strategyFor(LlmProviderId id) => _strategies[id]!;

  /// Unmodifiable list of all registered provider strategies in enum order.
  static List<LlmProviderStrategy> get allStrategies =>
      List<LlmProviderStrategy>.unmodifiable(
        LlmProviderId.values.map(strategyFor),
      );
}
