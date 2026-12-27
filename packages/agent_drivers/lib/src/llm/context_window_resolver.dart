import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_env_loader.dart';
import 'llm_provider_strategy.dart';
import 'model_family_catalog.dart';
import 'models_config.dart';
import 'ollama_metadata_client.dart';
import 'open_ai_compat_preset.dart';
import 'provider_endpoint_registry.dart';

/// Configuration and explicit overrides for [ContextWindowResolver] ([D-203], [D-209], [D-316], [D-405]).
class ContextWindowConfig {
  const ContextWindowConfig({
    this.modelOverrides = const <String, int>{},
    this.maxContextTokens,
    this.defaultLocalUnloadedCap = 32768,
    this.defaultLocalFallback = 32768,
    this.defaultCloudFallback = 131072,
    this.defaultOpenRouterFallback = 128000,
    this.defaultOpenAiFallback = 128000,
    this.defaultGeminiFallback = 131072,
    this.defaultNousPortalFallback = 131072,
    this.defaultOpenCodeGoFallback = 131072,
    this.defaultOpenAiCompatFallback = 32768,
    this.localProbeTimeout = const Duration(seconds: 3),
    this.remoteProbeTimeout = const Duration(seconds: 5),
  });

  /// Explicit context window overrides keyed by canonical model ID (`<providerId>/<modelName>`).
  final Map<String, int> modelOverrides;

  /// Optional session-wide effective context window cap (`--max-context-tokens`) ([D-316]).
  final int? maxContextTokens;

  /// Conservative cap applied to unloaded `local-ollama` models when `OLLAMA_CONTEXT_LENGTH` is unset.
  final int defaultLocalUnloadedCap;

  /// Conservative fallback for `local-ollama` when probing fails.
  final int defaultLocalFallback;

  /// Conservative fallback for `ollama-cloud` when probing fails.
  final int defaultCloudFallback;

  /// Conservative fallback for `openrouter` when catalog lookup fails.
  final int defaultOpenRouterFallback;

  /// Conservative fallback for `openai` when model family is unknown.
  final int defaultOpenAiFallback;

  /// Conservative fallback for `gemini` when `/v1beta/models` probe fails.
  final int defaultGeminiFallback;

  /// Conservative fallback for `nous-portal` when `/v1/models` probe fails.
  final int defaultNousPortalFallback;

  /// Conservative fallback for `opencode-go` when `/v1/models` probe fails.
  final int defaultOpenCodeGoFallback;

  /// Conservative fallback for `openai-compat` when `/props` and `/v1/models` probes fail.
  final int defaultOpenAiCompatFallback;

  final Duration localProbeTimeout;
  final Duration remoteProbeTimeout;
}

class _CatalogModelMeta {
  const _CatalogModelMeta({
    required this.contextLength,
    this.maxCompletionTokens,
  });

  final int contextLength;
  final int? maxCompletionTokens;
}

/// 7-provider effective context window resolver with session caching and safe fallbacks
/// ([D-203], [D-204], [D-209], [D-405], [D-1304], [D-1305], [D-1907]).
class ContextWindowResolver implements ContextWindowSource {
  ContextWindowResolver({
    this.config = const ContextWindowConfig(),
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openCodeGoBaseUrl,
    String? openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
    ProviderBaseUrlOverrides? baseUrlOverrides,
    ModelsConfig? modelsConfig,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    OllamaMetadataClient? ollamaMetadataClient,
    Map<String, String>? processEnvironment,
    DateTime Function()? clock,
  })  : _baseUrlOverrides = baseUrlOverrides ??
            ProviderBaseUrlOverrides(
              localOllamaBaseUrl: localOllamaBaseUrl,
              ollamaCloudBaseUrl: ollamaCloudBaseUrl,
              openRouterBaseUrl: openRouterBaseUrl,
              openAiBaseUrl: openAiBaseUrl,
              geminiBaseUrl: geminiBaseUrl,
              nousPortalBaseUrl: nousPortalBaseUrl,
              openCodeGoBaseUrl: openCodeGoBaseUrl,
              openAiCompatBaseUrl: openAiCompatBaseUrl,
              providerBaseUrls: providerBaseUrls,
            ),
        _modelsConfig = modelsConfig,
        _envLoader = envLoader,
        _redactor = redactor ?? envLoader?.redactor ?? SecretRedactor(),
        _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _processEnvironment = processEnvironment {
    _ollamaMetadataClient = ollamaMetadataClient ??
        OllamaMetadataClient(
          httpClient: _httpClient,
          redactor: _redactor,
          clock: clock,
        );
  }

  final ContextWindowConfig config;
  final ProviderBaseUrlOverrides _baseUrlOverrides;
  final ModelsConfig? _modelsConfig;
  final LlmEnvLoader? _envLoader;
  final SecretRedactor _redactor;
  final http.Client _httpClient;
  final bool _ownsClient;
  final Map<String, String>? _processEnvironment;
  late final OllamaMetadataClient _ollamaMetadataClient;

  /// Shared `/api/show` metadata client used for Ollama context window probing ([D-1305]).
  OllamaMetadataClient get ollamaMetadataClient => _ollamaMetadataClient;

  final Map<String, ContextWindowSpec> _localPsCache =
      <String, ContextWindowSpec>{};
  Map<String, _CatalogModelMeta>? _openRouterCatalogCache;
  Map<String, _CatalogModelMeta>? _geminiCatalogCache;
  Map<String, _CatalogModelMeta>? _nousPortalCatalogCache;
  Map<String, _CatalogModelMeta>? _openCodeGoCatalogCache;
  final Map<String, ContextWindowSpec> _openAiCompatCache =
      <String, ContextWindowSpec>{};

  static final RegExp _numCtxPattern = RegExp(
    r'^\s*num_ctx\s+(\d+)',
    multiLine: true,
    caseSensitive: false,
  );

  /// Validates [ContextWindowConfig.maxContextTokens] against Segment 0 + output reservation + 512 ([D-316]).
  SyscallError? validateMaxContextTokens({
    required PinnedSystemInstruction systemInstruction,
    TokenEstimator estimator = const TokenEstimator(),
    int reservedOutputTokens = 512,
  }) {
    return ContextPager.validateMaxContextTokens(
      maxContextTokens: config.maxContextTokens,
      systemInstruction: systemInstruction,
      estimator: estimator,
      reservedOutputTokens: reservedOutputTokens,
    );
  }

  @override
  Future<ContextWindowSpec> resolve(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  }) async {
    final ContextWindowSpec providerSpec;
    // Priority 1: Explicit configuration / test override ([D-203] §3.1(2)).
    final override = config.modelOverrides[model.canonicalId];
    if (override != null && override > 0) {
      providerSpec = ContextWindowSpec(
        contextWindowTokens: override,
        isLoadedExact: true,
        source: 'override',
      );
    } else {
      switch (model.provider) {
        case LlmProviderId.localOllama:
          providerSpec = await _resolveLocalOllama(
            model,
            forceRefreshPs: forceRefreshPs,
          );
        case LlmProviderId.ollamaCloud:
          providerSpec = await _resolveOllamaCloud(model);
        case LlmProviderId.openRouter:
          providerSpec = await _resolveOpenRouter(model);
        case LlmProviderId.openai:
          providerSpec = _resolveOpenAi(model);
        case LlmProviderId.gemini:
          providerSpec = await _resolveGemini(model);
        case LlmProviderId.nousPortal:
          providerSpec = await _resolveNousPortal(model);
        case LlmProviderId.opencodeGo:
          providerSpec = await _resolveOpenCodeGo(model);
        case LlmProviderId.openaiCompat:
        default:
          providerSpec = await _resolveOpenAiCompat(
            model,
            forceRefreshPs: forceRefreshPs,
          );
      }
    }
    return _applyMaxContextCap(providerSpec);
  }

  ContextWindowSpec _applyMaxContextCap(ContextWindowSpec providerSpec) {
    final cap = config.maxContextTokens;
    if (cap == null) {
      return providerSpec;
    }
    final effective = math.min(providerSpec.contextWindowTokens, cap);
    return ContextWindowSpec(
      contextWindowTokens: effective,
      maxCompletionTokens: providerSpec.maxCompletionTokens,
      isLoadedExact: providerSpec.isLoadedExact,
      source: '${providerSpec.source}:capped($cap)',
    );
  }

  /// Releases the internal HTTP client if owned by this resolver.
  void close() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  Future<ContextWindowSpec> _resolveLocalOllama(
    ModelIdentifier model, {
    required bool forceRefreshPs,
  }) async {
    final modelKey = model.modelName;

    if (!forceRefreshPs) {
      final cachedExact = _localPsCache[modelKey];
      if (cachedExact != null && cachedExact.isLoadedExact) {
        return cachedExact;
      }
    }

    final rootUri = _resolveOllamaRootUri(isCloud: false);

    // Step A: Probe GET /api/ps for the exact VRAM-allocated context_length ([D-209] §4.2).
    final psLength = await _probeLocalOllamaPs(rootUri, modelKey);
    if (psLength != null && psLength > 0) {
      final spec = ContextWindowSpec(
        contextWindowTokens: psLength,
        isLoadedExact: true,
        source: 'local-ollama:/api/ps',
      );
      _localPsCache[modelKey] = spec;
      return spec;
    }

    // If previously cached as loaded but no longer reported by /api/ps on refresh, drop stale ps cache.
    if (forceRefreshPs) {
      _localPsCache.remove(modelKey);
    }

    // Step B: Probe POST /api/show via shared OllamaMetadataClient
    // (10m positive cache shared with OllamaDriver; failures are never negatively cached [D-204], [D-1305]).
    final showPayload = await _ollamaMetadataClient.fetchShowForContextWindow(
      rootUri,
      modelKey,
      timeout: config.localProbeTimeout,
    );

    if (showPayload != null) {
      // B-1: Explicit `num_ctx` in Modelfile `parameters` string.
      final numCtx = _extractNumCtxFromParameters(showPayload['parameters']);
      if (numCtx != null && numCtx > 0) {
        return ContextWindowSpec(
          contextWindowTokens: numCtx,
          isLoadedExact: false,
          source: 'local-ollama:/api/show:num_ctx',
        );
      }

      // B-2: `min(model_info["*.context_length"], OLLAMA_CONTEXT_LENGTH ?? defaultLocalUnloadedCap)`.
      final archMax = _extractArchContextLength(showPayload['model_info']);
      if (archMax != null && archMax > 0) {
        final envCap = _resolveLocalUnloadedCap();
        return ContextWindowSpec(
          contextWindowTokens: math.min(archMax, envCap),
          isLoadedExact: false,
          source: 'local-ollama:/api/show:capped',
        );
      }
    }

    // Step C: Conservative fallback.
    return ContextWindowSpec(
      contextWindowTokens: config.defaultLocalFallback,
      isLoadedExact: false,
      source: 'fallback:local-ollama',
    );
  }

  Future<ContextWindowSpec> _resolveOllamaCloud(ModelIdentifier model) async {
    final modelKey = model.modelName;
    final rootUri = _resolveOllamaRootUri(isCloud: true);
    final apiKey = ProviderEndpointRegistry.resolveApiKey(
      LlmProviderId.ollamaCloud,
      envLoader: _envLoader,
      redactor: _redactor,
      processEnvironment: _processEnvironment,
    );
    final headers = (apiKey != null && apiKey.isNotEmpty)
        ? <String, String>{'Authorization': 'Bearer $apiKey'}
        : null;

    final showPayload = await _ollamaMetadataClient.fetchShowForContextWindow(
      rootUri,
      modelKey,
      headers: headers,
      timeout: config.remoteProbeTimeout,
    );
    if (showPayload != null) {
      final archMax = _extractArchContextLength(showPayload['model_info']);
      if (archMax != null && archMax > 0) {
        return ContextWindowSpec(
          contextWindowTokens: archMax,
          isLoadedExact: true,
          source: 'ollama-cloud:/api/show',
        );
      }
    }

    return ContextWindowSpec(
      contextWindowTokens: config.defaultCloudFallback,
      isLoadedExact: false,
      source: 'fallback:ollama-cloud',
    );
  }

  Future<ContextWindowSpec> _resolveOpenRouter(ModelIdentifier model) async {
    var catalog = _openRouterCatalogCache;
    if (catalog == null) {
      catalog = await _fetchOpenRouterCompatibleCatalog(
        uri: _resolveOpenRouterModelsUri(),
        apiKey: ProviderEndpointRegistry.resolveApiKey(
          LlmProviderId.openRouter,
          envLoader: _envLoader,
          redactor: _redactor,
          processEnvironment: _processEnvironment,
        ),
      );
      if (catalog != null) {
        _openRouterCatalogCache = catalog;
      }
    }

    if (catalog != null) {
      final meta = catalog[model.modelName];
      if (meta != null && meta.contextLength > 0) {
        return ContextWindowSpec(
          contextWindowTokens: meta.contextLength,
          maxCompletionTokens: meta.maxCompletionTokens,
          isLoadedExact: true,
          source: 'openrouter:/models',
        );
      }
    }

    return ContextWindowSpec(
      contextWindowTokens: config.defaultOpenRouterFallback,
      isLoadedExact: false,
      source: 'fallback:openrouter',
    );
  }

  ContextWindowSpec _resolveOpenAi(ModelIdentifier model) {
    final knownCtx = ModelFamilyCatalog.lookupStaticContextWindow(
      LlmProviderId.openai,
      model.modelName,
    );

    if (knownCtx != null) {
      return ContextWindowSpec(
        contextWindowTokens: knownCtx,
        isLoadedExact: false,
        source: 'openai:static',
      );
    }

    return ContextWindowSpec(
      contextWindowTokens: config.defaultOpenAiFallback,
      isLoadedExact: false,
      source: 'fallback:openai',
    );
  }

  Future<ContextWindowSpec> _resolveGemini(ModelIdentifier model) async {
    var catalog = _geminiCatalogCache;
    if (catalog == null) {
      catalog = await _fetchGeminiCatalog();
      if (catalog != null) {
        _geminiCatalogCache = catalog;
      }
    }

    if (catalog != null) {
      var lookupKey = model.modelName.trim();
      if (lookupKey.startsWith('models/')) {
        lookupKey = lookupKey.substring('models/'.length);
      }
      final meta = catalog[lookupKey] ?? catalog[model.modelName.trim()];
      if (meta != null && meta.contextLength > 0) {
        return ContextWindowSpec(
          contextWindowTokens: meta.contextLength,
          maxCompletionTokens: meta.maxCompletionTokens,
          isLoadedExact: true,
          source: 'gemini:/v1beta/models',
        );
      }
    }

    return ContextWindowSpec(
      contextWindowTokens: config.defaultGeminiFallback,
      isLoadedExact: false,
      source: 'fallback:gemini',
    );
  }

  Future<ContextWindowSpec> _resolveNousPortal(ModelIdentifier model) async {
    var catalog = _nousPortalCatalogCache;
    if (catalog == null) {
      catalog = await _fetchOpenRouterCompatibleCatalog(
        uri: _resolveNousPortalModelsUri(),
        apiKey: ProviderEndpointRegistry.resolveApiKey(
          LlmProviderId.nousPortal,
          envLoader: _envLoader,
          redactor: _redactor,
          processEnvironment: _processEnvironment,
        ),
      );
      if (catalog != null) {
        _nousPortalCatalogCache = catalog;
      }
    }

    if (catalog != null) {
      final meta = catalog[model.modelName];
      if (meta != null && meta.contextLength > 0) {
        return ContextWindowSpec(
          contextWindowTokens: meta.contextLength,
          maxCompletionTokens: meta.maxCompletionTokens,
          isLoadedExact: true,
          source: 'nous-portal:/models',
        );
      }
    }

    return ContextWindowSpec(
      contextWindowTokens: config.defaultNousPortalFallback,
      isLoadedExact: false,
      source: 'fallback:nous-portal',
    );
  }

  Future<ContextWindowSpec> _resolveOpenCodeGo(ModelIdentifier model) async {
    var catalog = _openCodeGoCatalogCache;
    if (catalog == null) {
      catalog = await _fetchOpenRouterCompatibleCatalog(
        uri: _resolveOpenCodeGoModelsUri(),
        apiKey: ProviderEndpointRegistry.resolveApiKey(
          LlmProviderId.opencodeGo,
          envLoader: _envLoader,
          redactor: _redactor,
          processEnvironment: _processEnvironment,
        ),
      );
      if (catalog != null) {
        _openCodeGoCatalogCache = catalog;
      }
    }

    if (catalog != null) {
      final meta = catalog[model.modelName];
      if (meta != null && meta.contextLength > 0) {
        return ContextWindowSpec(
          contextWindowTokens: meta.contextLength,
          maxCompletionTokens: meta.maxCompletionTokens,
          isLoadedExact: true,
          source: 'opencode-go:/models',
        );
      }
    }

    return ContextWindowSpec(
      contextWindowTokens: config.defaultOpenCodeGoFallback,
      isLoadedExact: false,
      source: 'fallback:opencode-go',
    );
  }

  Future<ContextWindowSpec> _resolveOpenAiCompat(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  }) async {
    final provider = model.provider;
    final cacheKey = model.canonicalId;
    final modelKey = model.modelName;
    if (!forceRefreshPs) {
      final cached = _openAiCompatCache[cacheKey];
      if (cached != null) {
        return cached;
      }
    }

    final providerCfg = _modelsConfig?.forProvider(provider);
    final isLocal =
        provider == LlmProviderId.openaiCompat ? true : (providerCfg?.isLocal ?? true);
    final fallbackTokens =
        isLocal ? config.defaultOpenAiCompatFallback : config.defaultCloudFallback;
    final fallbackSpec = ContextWindowSpec(
      contextWindowTokens: fallbackTokens,
      isLoadedExact: false,
      source: 'fallback:${provider.id}',
    );

    final String? rawBase;
    if (provider == LlmProviderId.openaiCompat) {
      rawBase = LlmProviderRegistry.strategyFor(LlmProviderId.openaiCompat)
          .resolveEffectiveBaseUrl(
        overrides: _baseUrlOverrides,
        configBaseUrl: providerCfg?.baseUrl,
        envLoader: _envLoader,
        processEnvironment: _processEnvironment,
      );
    } else {
      rawBase = _baseUrlOverrides.forProvider(provider) ?? providerCfg?.baseUrl;
    }
    if (rawBase == null || rawBase.trim().isEmpty) {
      return fallbackSpec;
    }

    final String? apiKey;
    if (provider == LlmProviderId.openaiCompat) {
      apiKey = ProviderEndpointRegistry.resolveApiKey(
        LlmProviderId.openaiCompat,
        envLoader: _envLoader,
        redactor: _redactor,
        processEnvironment: _processEnvironment,
      );
    } else {
      final apiKeyEnv = providerCfg?.apiKeyEnv;
      apiKey = apiKeyEnv != null
          ? ProviderEndpointRegistry.resolveApiKey(
              provider,
              envLoader: _envLoader,
              redactor: _redactor,
              processEnvironment: _processEnvironment,
              overrideEnvVars: <String>[apiKeyEnv],
            )
          : null;
    }
    final headers = <String, String>{
      'Accept': 'application/json',
      if (apiKey != null) 'Authorization': 'Bearer $apiKey',
    };

    // Remote dynamic openai-compat (`local: false`): probe `/v1/models` only, then cloud fallback.
    if (!isLocal) {
      final preset = OpenAiCompatProviderPreset.forDynamicProvider(
        providerCfg ??
            ProviderModelsConfig(
              provider: provider,
              type: 'openai-compat',
              baseUrl: rawBase,
              isLocal: false,
            ),
      );
      try {
        final modelsUri = preset.normalizeCatalogUri(rawBase);
        final response = await _httpClient
            .get(modelsUri, headers: headers)
            .timeout(config.remoteProbeTimeout);
        if (response.statusCode >= 200 && response.statusCode < 300) {
          final resolved = _extractOpenAiCompatModelsContext(
            response.body,
            modelKey: modelKey,
          );
          if (resolved != null && resolved.contextLength > 0) {
            final spec = ContextWindowSpec(
              contextWindowTokens: resolved.contextLength,
              maxCompletionTokens: resolved.maxCompletionTokens,
              isLoadedExact: true,
              source: '${provider.id}:/v1/models',
            );
            _openAiCompatCache[cacheKey] = spec;
            return spec;
          }
        }
      } catch (_) {
        // Fall back to defaultCloudFallback.
      }
      return fallbackSpec;
    }

    final Uri rootUri;
    try {
      rootUri = ProviderEndpointRegistry.deriveOpenAiCompatRootUri(rawBase);
    } on LlmDriverException {
      return fallbackSpec;
    }

    // Step 1: Probe GET <root>/props for llama-server / Strata default_generation_settings.n_ctx ([D-405]).
    final propsUri = ProviderEndpointRegistry.appendPath(rootUri, '/props');
    try {
      final response = await _httpClient
          .get(propsUri, headers: headers)
          .timeout(config.localProbeTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final decoded = jsonDecode(response.body);
        if (decoded is Map) {
          final genSettings = decoded['default_generation_settings'];
          if (genSettings is Map) {
            final nCtx = (genSettings['n_ctx'] as num?)?.toInt();
            if (nCtx != null && nCtx > 0) {
              final spec = ContextWindowSpec(
                contextWindowTokens: nCtx,
                isLoadedExact: true,
                source: '${provider.id}:/props',
              );
              _openAiCompatCache[cacheKey] = spec;
              return spec;
            }
          }
        }
      }
    } catch (_) {
      // Fall through to /v1/models.
    }

    // Step 2: Probe GET <root>/v1/models for meta.n_ctx / meta.n_ctx_train / context_length ([D-405], [D-3205]).
    final modelsUri = ProviderEndpointRegistry.appendPath(rootUri, '/v1/models');
    try {
      final response = await _httpClient
          .get(modelsUri, headers: headers)
          .timeout(config.localProbeTimeout);
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final resolved = _extractOpenAiCompatModelsContext(
          response.body,
          modelKey: modelKey,
        );
        if (resolved != null && resolved.contextLength > 0) {
          final spec = ContextWindowSpec(
            contextWindowTokens: resolved.contextLength,
            maxCompletionTokens: resolved.maxCompletionTokens,
            isLoadedExact: false,
            source: '${provider.id}:/v1/models',
          );
          _openAiCompatCache[cacheKey] = spec;
          return spec;
        }
      }
    } catch (_) {
      // Fall through to Ollama-compatible probe.
    }

    // Step 3: Probe Ollama-compatible endpoints (/api/ps -> /api/show) when
    // openai-compat points at a remote Ollama server.
    final psLength = await _probeLocalOllamaPs(rootUri, modelKey);
    if (psLength != null && psLength > 0) {
      final spec = ContextWindowSpec(
        contextWindowTokens: psLength,
        isLoadedExact: true,
        source: '${provider.id}:/api/ps',
      );
      _openAiCompatCache[cacheKey] = spec;
      return spec;
    }

    if (forceRefreshPs) {
      _openAiCompatCache.remove(cacheKey);
    }

    final showPayload = await _ollamaMetadataClient.fetchShowForContextWindow(
      rootUri,
      modelKey,
      timeout: config.localProbeTimeout,
    );
    if (showPayload != null) {
      final numCtx = _extractNumCtxFromParameters(showPayload['parameters']);
      if (numCtx != null && numCtx > 0) {
        return ContextWindowSpec(
          contextWindowTokens: numCtx,
          isLoadedExact: false,
          source: '${provider.id}:/api/show:num_ctx',
        );
      }

      final archMax = _extractArchContextLength(showPayload['model_info']);
      if (archMax != null && archMax > 0) {
        final envCap = _resolveLocalUnloadedCap();
        return ContextWindowSpec(
          contextWindowTokens: math.min(archMax, envCap),
          isLoadedExact: false,
          source: '${provider.id}:/api/show:capped',
        );
      }
    }

    return fallbackSpec;
  }

  static _CatalogModelMeta? _extractOpenAiCompatModelsContext(
    String rawBody, {
    required String modelKey,
  }) {
    final decoded = jsonDecode(rawBody);
    if (decoded is! Map || decoded['data'] is! List) {
      return null;
    }
    final data = decoded['data'] as List;
    _CatalogModelMeta? matchedMeta;
    _CatalogModelMeta? firstMeta;
    for (final item in data) {
      if (item is! Map) {
        continue;
      }
      int? ctx;
      int? maxComp;
      final meta = item['meta'];
      if (meta is Map) {
        ctx = ((meta['n_ctx'] ?? meta['n_ctx_train']) as num?)?.toInt();
      }
      if (ctx == null || ctx <= 0) {
        final topProvider = item['top_provider'];
        if (topProvider is Map) {
          ctx = (topProvider['context_length'] as num?)?.toInt();
          maxComp = (topProvider['max_completion_tokens'] as num?)?.toInt();
        }
      }
      if (ctx == null || ctx <= 0) {
        ctx = (item['context_length'] as num?)?.toInt();
      }
      if (ctx == null || ctx <= 0) {
        continue;
      }
      final candidate = _CatalogModelMeta(
        contextLength: ctx,
        maxCompletionTokens:
            (maxComp != null && maxComp > 0) ? maxComp : null,
      );
      firstMeta ??= candidate;
      final id = item['id'];
      if (id is String && id.trim() == modelKey.trim()) {
        matchedMeta = candidate;
        break;
      }
    }
    return matchedMeta ?? firstMeta;
  }

  Future<int?> _probeLocalOllamaPs(Uri rootUri, String modelName) async {
    final uri = ProviderEndpointRegistry.appendPath(rootUri, '/api/ps');
    try {
      final response = await _httpClient
          .get(uri, headers: const <String, String>{'Accept': 'application/json'})
          .timeout(config.localProbeTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        return null;
      }
      final models = decoded['models'];
      if (models is! List) {
        return null;
      }
      for (final item in models) {
        if (item is! Map) {
          continue;
        }
        final entryName = (item['name'] as String?) ?? (item['model'] as String?);
        if (entryName == null) {
          continue;
        }
        if (_ollamaModelNamesMatch(entryName, modelName)) {
          final ctx = (item['context_length'] as num?)?.toInt();
          if (ctx != null && ctx > 0) {
            return ctx;
          }
        }
      }
      return null;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, _CatalogModelMeta>?> _fetchOpenRouterCompatibleCatalog({
    required Uri uri,
    required String? apiKey,
  }) async {
    if (apiKey != null) {
      _redactor.registerSecret(apiKey);
    }
    final headers = <String, String>{
      'Accept': 'application/json',
      if (apiKey != null) 'Authorization': 'Bearer $apiKey',
    };
    try {
      final response = await _httpClient
          .get(uri, headers: headers)
          .timeout(config.remoteProbeTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        return null;
      }
      final data = decoded['data'];
      if (data is! List) {
        return null;
      }
      final map = <String, _CatalogModelMeta>{};
      for (final item in data) {
        if (item is! Map) {
          continue;
        }
        final id = item['id'];
        if (id is! String || id.trim().isEmpty) {
          continue;
        }
        final topProvider = item['top_provider'];
        int? topCtx;
        int? topMaxComp;
        if (topProvider is Map) {
          topCtx = (topProvider['context_length'] as num?)?.toInt();
          topMaxComp = (topProvider['max_completion_tokens'] as num?)?.toInt();
        }
        final rootCtx = (item['context_length'] as num?)?.toInt();
        final resolvedCtx =
            (topCtx != null && topCtx > 0) ? topCtx : rootCtx;
        if (resolvedCtx != null && resolvedCtx > 0) {
          map[id.trim()] = _CatalogModelMeta(
            contextLength: resolvedCtx,
            maxCompletionTokens:
                (topMaxComp != null && topMaxComp > 0) ? topMaxComp : null,
          );
        }
      }
      return map;
    } catch (_) {
      return null;
    }
  }

  Future<Map<String, _CatalogModelMeta>?> _fetchGeminiCatalog() async {
    final uri = _resolveGeminiModelsUri();
    final apiKey = ProviderEndpointRegistry.resolveApiKey(
      LlmProviderId.gemini,
      envLoader: _envLoader,
      redactor: _redactor,
      processEnvironment: _processEnvironment,
    );
    final headers = <String, String>{
      'Accept': 'application/json',
      'x-goog-api-key': ?apiKey,
    };
    try {
      final response = await _httpClient
          .get(uri, headers: headers)
          .timeout(config.remoteProbeTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        return null;
      }
      final decoded = jsonDecode(response.body);
      if (decoded is! Map) {
        return null;
      }
      final models = decoded['models'];
      if (models is! List) {
        return null;
      }
      final map = <String, _CatalogModelMeta>{};
      for (final item in models) {
        if (item is! Map) {
          continue;
        }
        final rawName = item['name'];
        if (rawName is! String || rawName.trim().isEmpty) {
          continue;
        }
        final inputLimit = (item['inputTokenLimit'] as num?)?.toInt();
        if (inputLimit == null || inputLimit <= 0) {
          continue;
        }
        final outputLimit = (item['outputTokenLimit'] as num?)?.toInt();
        final meta = _CatalogModelMeta(
          contextLength: inputLimit,
          maxCompletionTokens:
              (outputLimit != null && outputLimit > 0) ? outputLimit : null,
        );
        final trimmedName = rawName.trim();
        map[trimmedName] = meta;
        if (trimmedName.startsWith('models/')) {
          map[trimmedName.substring('models/'.length)] = meta;
        }
      }
      return map;
    } catch (_) {
      return null;
    }
  }

  Uri _resolveOllamaRootUri({required bool isCloud}) {
    final provider =
        isCloud ? LlmProviderId.ollamaCloud : LlmProviderId.localOllama;
    final strategy = LlmProviderRegistry.strategyFor(provider);
    final raw = strategy.resolveEffectiveBaseUrl(
          overrides: _baseUrlOverrides,
          envLoader: _envLoader,
          processEnvironment: _processEnvironment,
        ) ??
        strategy.endpointSpec.defaultBaseUrl!;
    return ProviderEndpointRegistry.normalizeOllamaRootUri(raw);
  }

  Uri _resolveOpenRouterModelsUri() {
    final strategy = LlmProviderRegistry.strategyFor(LlmProviderId.openRouter);
    final raw = strategy.resolveEffectiveBaseUrl(
          overrides: _baseUrlOverrides,
          envLoader: _envLoader,
          processEnvironment: _processEnvironment,
        ) ??
        ProviderEndpointRegistry.defaultOpenRouterBaseUrl;
    return strategy.normalizeModelsCatalogUri(raw);
  }

  Uri _resolveNousPortalModelsUri() {
    final strategy = LlmProviderRegistry.strategyFor(LlmProviderId.nousPortal);
    final raw = strategy.resolveEffectiveBaseUrl(
          overrides: _baseUrlOverrides,
          envLoader: _envLoader,
          processEnvironment: _processEnvironment,
        ) ??
        ProviderEndpointRegistry.defaultNousPortalBaseUrl;
    return strategy.normalizeModelsCatalogUri(raw);
  }

  Uri _resolveOpenCodeGoModelsUri() {
    final strategy = LlmProviderRegistry.strategyFor(LlmProviderId.opencodeGo);
    final raw = strategy.resolveEffectiveBaseUrl(
          overrides: _baseUrlOverrides,
          envLoader: _envLoader,
          processEnvironment: _processEnvironment,
        ) ??
        ProviderEndpointRegistry.defaultOpenCodeGoBaseUrl;
    return strategy.normalizeModelsCatalogUri(raw);
  }

  Uri _resolveGeminiModelsUri() {
    final strategy = LlmProviderRegistry.strategyFor(LlmProviderId.gemini);
    final raw = strategy.resolveEffectiveBaseUrl(
          overrides: _baseUrlOverrides,
          envLoader: _envLoader,
          processEnvironment: _processEnvironment,
        ) ??
        ProviderEndpointRegistry.defaultGeminiBaseUrl;
    return strategy.normalizeModelsCatalogUri(raw);
  }

  int _resolveLocalUnloadedCap() {
    final raw = ProviderEndpointRegistry.resolveEnv(
      'OLLAMA_CONTEXT_LENGTH',
      envLoader: _envLoader,
      processEnvironment: _processEnvironment,
    );
    if (raw != null) {
      final parsed = int.tryParse(raw.trim());
      if (parsed != null && parsed > 0) {
        return parsed;
      }
    }
    return config.defaultLocalUnloadedCap;
  }

  static bool _ollamaModelNamesMatch(String psEntryName, String requestedName) {
    final a = psEntryName.trim();
    final b = requestedName.trim();
    if (a == b) {
      return true;
    }
    final aNorm = a.contains(':') ? a : '$a:latest';
    final bNorm = b.contains(':') ? b : '$b:latest';
    return aNorm == bNorm;
  }

  static int? _extractNumCtxFromParameters(Object? rawParameters) {
    if (rawParameters is! String || rawParameters.isEmpty) {
      return null;
    }
    final match = _numCtxPattern.firstMatch(rawParameters);
    if (match == null) {
      return null;
    }
    return int.tryParse(match.group(1)!);
  }

  static int? _extractArchContextLength(Object? rawModelInfo) {
    if (rawModelInfo is! Map) {
      return null;
    }
    int? maxVal;
    for (final entry in rawModelInfo.entries) {
      final key = entry.key.toString();
      if (key == 'context_length' || key.endsWith('.context_length')) {
        final val = (entry.value as num?)?.toInt();
        if (val != null && val > 0) {
          if (maxVal == null || val > maxVal) {
            maxVal = val;
          }
        }
      }
    }
    return maxVal;
  }
}
