import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'models_config.dart';
import 'provider_endpoint_registry.dart';

/// A single chat-capable model entry resolved by [ModelCatalogService] ([D-409]).
class ModelCatalogEntry {
  const ModelCatalogEntry({
    required this.id,
    required this.provider,
    required this.modelName,
    String? displayName,
    String? description,
    this.isManual = false,
    this.supportsVision,
  })  : displayName = displayName ?? id,
        description = description ?? id;

  /// Canonical `<providerId>/<modelName>` identifier.
  final String id;
  final LlmProviderId provider;
  final String modelName;
  final String displayName;
  final String description;
  final bool isManual;

  /// Whether this model supports image (vision) input as reported by the provider catalog ([D-1712]).
  final bool? supportsVision;

  ModelIdentifier get identifier =>
      ModelIdentifier(provider: provider, modelName: modelName);

  @override
  bool operator ==(Object other) {
    return other is ModelCatalogEntry &&
        other.id == id &&
        other.provider == provider &&
        other.modelName == modelName &&
        other.displayName == displayName &&
        other.description == description &&
        other.isManual == isManual &&
        other.supportsVision == supportsVision;
  }

  @override
  int get hashCode => Object.hash(
        id,
        provider,
        modelName,
        displayName,
        description,
        isManual,
        supportsVision,
      );
}

/// Fetches chat-capable models once at startup with in-memory caching,
/// single-flight deduplication, and per-provider fault isolation ([D-409], [D-1304]).
class ModelCatalogService {
  ModelCatalogService({
    http.Client? httpClient,
    SecretRedactor? redactor,
    this.localTimeout = const Duration(seconds: 3),
    this.cloudTimeout = const Duration(seconds: 5),
    void Function(String warning)? onWarning,
    this.localOllamaBaseUrl,
    this.ollamaCloudBaseUrl,
    this.openRouterBaseUrl,
    this.openAiBaseUrl,
    this.geminiBaseUrl,
    this.nousPortalBaseUrl,
    this.openAiCompatBaseUrl,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _redactor = redactor ?? SecretRedactor(),
        _onWarning = onWarning;

  static const String defaultOpenAiBaseUrl =
      ProviderEndpointRegistry.defaultOpenAiBaseUrl;
  static const String defaultGeminiBaseUrl =
      ProviderEndpointRegistry.defaultGeminiBaseUrl;
  static const String defaultNousPortalBaseUrl =
      ProviderEndpointRegistry.defaultNousPortalBaseUrl;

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

  final http.Client _httpClient;
  final bool _ownsClient;
  final SecretRedactor _redactor;
  final Duration localTimeout;
  final Duration cloudTimeout;
  final void Function(String warning)? _onWarning;

  final String? localOllamaBaseUrl;
  final String? ollamaCloudBaseUrl;
  final String? openRouterBaseUrl;
  final String? openAiBaseUrl;
  final String? geminiBaseUrl;
  final String? nousPortalBaseUrl;
  final String? openAiCompatBaseUrl;

  final Map<LlmProviderId, List<ModelCatalogEntry>> _fetchedCache =
      <LlmProviderId, List<ModelCatalogEntry>>{};
  final Map<LlmProviderId, Future<List<ModelCatalogEntry>>> _inFlightFetches =
      <LlmProviderId, Future<List<ModelCatalogEntry>>>{};
  final Set<LlmProviderId> _attemptedProviders = <LlmProviderId>{};
  final List<String> _warnings = <String>[];

  /// Non-fatal warnings recorded during catalog fetches (secrets redacted).
  UnmodifiableListView<String> get warnings =>
      UnmodifiableListView<String>(_warnings);

  /// Whether [provider] has already been fetched (or attempted) in this process.
  bool hasAttemptedProvider(LlmProviderId provider) =>
      _attemptedProviders.contains(provider);

  /// Synchronously looks up cached vision support for [model] without issuing any HTTP calls ([D-1712]).
  bool? cachedSupportsVision(ModelIdentifier model) {
    final entries = _fetchedCache[model.provider];
    if (entries == null || entries.isEmpty) {
      return null;
    }
    final target = model.modelName.trim();
    final targetLower = target.toLowerCase();
    ModelCatalogEntry? ciMatch;
    for (final entry in entries) {
      if (entry.modelName == target) {
        return entry.supportsVision;
      }
      if (ciMatch == null && entry.modelName.toLowerCase() == targetLower) {
        ciMatch = entry;
      }
    }
    return ciMatch?.supportsVision;
  }

  /// Resolves the available chat models under [policy], fetching each enabled
  /// `autoFetch: true` provider at most once in parallel ([D-409], [D-407]).
  Future<List<ModelCatalogEntry>> resolveOptions(ModelPolicy policy) async {
    final fetchFutures = <Future<List<ModelCatalogEntry>>>[];
    for (final provider in LlmProviderId.values) {
      if (!policy.isProviderEnabled(provider) ||
          !policy.configFor(provider).autoFetch) {
        continue;
      }
      if (_attemptedProviders.contains(provider)) {
        continue;
      }
      final inFlight = _inFlightFetches[provider];
      if (inFlight != null) {
        fetchFutures.add(inFlight);
      } else {
        final future = _fetchProviderWithGuard(provider, policy);
        _inFlightFetches[provider] = future;
        fetchFutures.add(future);
      }
    }

    if (fetchFutures.isNotEmpty) {
      await Future.wait<List<ModelCatalogEntry>>(fetchFutures);
    }

    final resolved = <ModelCatalogEntry>[];
    for (final provider in LlmProviderId.values) {
      if (!policy.isProviderEnabled(provider)) {
        continue;
      }
      final cfg = policy.configFor(provider);
      final cachedEntries =
          _fetchedCache[provider] ?? const <ModelCatalogEntry>[];
      final cachedVisionByExact = <String, bool?>{
        for (final entry in cachedEntries) entry.modelName: entry.supportsVision,
      };
      final cachedVisionByLower = <String, bool?>{
        for (final entry in cachedEntries)
          entry.modelName.toLowerCase(): entry.supportsVision,
      };
      final manualEntries = <ModelCatalogEntry>[
        for (final modelName in cfg.models)
          ModelCatalogEntry(
            id: '${provider.id}/$modelName',
            provider: provider,
            modelName: modelName,
            displayName: '${provider.id}/$modelName',
            description: 'Configured ${provider.id} model',
            isManual: true,
            supportsVision: cachedVisionByExact[modelName] ??
                cachedVisionByLower[modelName.toLowerCase()],
          ),
      ];
      final fetchedEntries = cfg.autoFetch
          ? cachedEntries
          : const <ModelCatalogEntry>[];
      resolved.addAll(
        policy.mergeCatalogEntries<ModelCatalogEntry>(
          provider: provider,
          manualEntries: manualEntries,
          fetchedEntries: fetchedEntries,
          canonicalIdOf: (entry) => entry.id,
        ),
      );
    }
    return resolved;
  }

  /// Releases the underlying HTTP client if owned by this service.
  void close() {
    if (_ownsClient) {
      _httpClient.close();
    }
  }

  Future<List<ModelCatalogEntry>> _fetchProviderWithGuard(
    LlmProviderId provider,
    ModelPolicy policy,
  ) async {
    final timeout = _isLocalProvider(provider) ? localTimeout : cloudTimeout;
    try {
      final entries = await _fetchProvider(provider, policy).timeout(timeout);
      _fetchedCache[provider] = List<ModelCatalogEntry>.unmodifiable(entries);
      return entries;
    } catch (e) {
      final safeError = _redactText(e.toString(), policy);
      _recordWarning(
        'Model catalog fetch failed for ${provider.id}: $safeError',
      );
      _fetchedCache[provider] = const <ModelCatalogEntry>[];
      return const <ModelCatalogEntry>[];
    } finally {
      _attemptedProviders.add(provider);
      _inFlightFetches.remove(provider);
    }
  }

  Future<List<ModelCatalogEntry>> _fetchProvider(
    LlmProviderId provider,
    ModelPolicy policy,
  ) async {
    final endpoint = _resolveModelsUri(provider, policy);
    final headers = _buildHeaders(provider, policy);

    final response = await _httpClient.get(endpoint, headers: headers);
    if (response.statusCode < 200 || response.statusCode >= 300) {
      final safeBody = _redactText(response.body, policy);
      throw StateError(
        'HTTP ${response.statusCode} from $endpoint: $safeBody',
      );
    }

    final decoded = jsonDecode(response.body);
    if (decoded is! Map) {
      throw const FormatException('Expected JSON object from models endpoint.');
    }

    switch (provider) {
      case LlmProviderId.localOllama:
      case LlmProviderId.ollamaCloud:
        return _parseOllamaTags(provider, decoded);
      case LlmProviderId.openRouter:
        return _parseOpenRouterModels(decoded);
      case LlmProviderId.openai:
        return _parseOpenAiModels(decoded);
      case LlmProviderId.gemini:
        return _parseGeminiModels(decoded);
      case LlmProviderId.nousPortal:
        return _parseNousPortalModels(decoded);
      case LlmProviderId.openaiCompat:
        return _parseOpenAiCompatModels(decoded);
    }
  }

  List<ModelCatalogEntry> _parseOllamaTags(
    LlmProviderId provider,
    Map<dynamic, dynamic> decoded,
  ) {
    final rawModels = decoded['models'];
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
      } else if (rawName.toLowerCase().contains('embed')) {
        continue;
      }
      entries.add(
        ModelCatalogEntry(
          id: '${provider.id}/$rawName',
          provider: provider,
          modelName: rawName,
          displayName: '${provider.id}/$rawName',
          description: 'Fetched from ${provider.id}',
          supportsVision: supportsVision,
        ),
      );
    }
    return entries;
  }

  List<ModelCatalogEntry> _parseOpenRouterModels(
    Map<dynamic, dynamic> decoded,
  ) {
    final rawData = decoded['data'];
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

  List<ModelCatalogEntry> _parseOpenAiModels(Map<dynamic, dynamic> decoded) {
    final rawData = decoded['data'];
    if (rawData is! List) {
      return const <ModelCatalogEntry>[];
    }
    final entries = <ModelCatalogEntry>[];
    for (final item in rawData) {
      if (item is! Map) {
        continue;
      }
      final id = item['id']?.toString().trim() ?? '';
      if (id.isEmpty || _isExcludedOpenAiModel(id)) {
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

  static bool _isExcludedOpenAiModel(String id) {
    final lower = id.toLowerCase();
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

  List<ModelCatalogEntry> _parseGeminiModels(Map<dynamic, dynamic> decoded) {
    final rawModels = decoded['models'];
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
      var rawName = item['name']?.toString().trim() ?? '';
      if (rawName.startsWith('models/')) {
        rawName = rawName.substring('models/'.length).trim();
      }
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

  List<ModelCatalogEntry> _parseNousPortalModels(
    Map<dynamic, dynamic> decoded,
  ) {
    final rawData = decoded['data'];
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
      } else if (lower.contains('embed') || lower.contains('rerank')) {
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

  List<ModelCatalogEntry> _parseOpenAiCompatModels(
    Map<dynamic, dynamic> decoded,
  ) {
    final rawData = decoded['data'];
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
      if (lower.contains('embed') || lower.contains('rerank')) {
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

  String? _explicitBaseUrlFor(LlmProviderId provider) {
    return switch (provider) {
      LlmProviderId.localOllama => localOllamaBaseUrl,
      LlmProviderId.ollamaCloud => ollamaCloudBaseUrl,
      LlmProviderId.openRouter => openRouterBaseUrl,
      LlmProviderId.openai => openAiBaseUrl,
      LlmProviderId.gemini => geminiBaseUrl,
      LlmProviderId.nousPortal => nousPortalBaseUrl,
      LlmProviderId.openaiCompat => openAiCompatBaseUrl,
    };
  }

  Uri _resolveModelsUri(LlmProviderId provider, ModelPolicy policy) {
    if (provider == LlmProviderId.openaiCompat) {
      final raw = openAiCompatBaseUrl ?? policy.resolveOpenAiCompatBaseUrl();
      if (raw == null || raw.trim().isEmpty) {
        throw StateError('openai-compat baseUrl is not configured.');
      }
      return ProviderEndpointRegistry.normalizeModelsCatalogUri(provider, raw);
    }
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
      provider,
      explicitBaseUrl: _explicitBaseUrlFor(provider),
      configBaseUrl: policy.configFor(provider).baseUrl,
      configBeforeEnv: true,
      envLoader: policy.envLoader,
    );
    if (raw == null || raw.trim().isEmpty) {
      throw StateError('${provider.id} baseUrl is not configured.');
    }
    return ProviderEndpointRegistry.normalizeModelsCatalogUri(provider, raw);
  }

  Map<String, String> _buildHeaders(
    LlmProviderId provider,
    ModelPolicy policy,
  ) {
    final headers = <String, String>{
      'Accept': 'application/json',
    };
    if (provider == LlmProviderId.localOllama) {
      return headers;
    }
    final key = ProviderEndpointRegistry.resolveApiKey(
      provider,
      envLoader: policy.envLoader,
      redactor: _redactor,
    );
    if (key == null) {
      return headers;
    }
    if (provider == LlmProviderId.gemini) {
      headers['x-goog-api-key'] = key;
    } else {
      headers['Authorization'] = 'Bearer $key';
    }
    return headers;
  }

  static bool _isLocalProvider(LlmProviderId provider) {
    return provider == LlmProviderId.localOllama ||
        provider == LlmProviderId.openaiCompat;
  }

  String _redactText(String input, ModelPolicy policy) {
    var result = _redactor.redactString(input);
    result = policy.envLoader.redactor.redactString(result);
    return result;
  }

  void _recordWarning(String warning) {
    _warnings.add(warning);
    _onWarning?.call(warning);
  }
}
