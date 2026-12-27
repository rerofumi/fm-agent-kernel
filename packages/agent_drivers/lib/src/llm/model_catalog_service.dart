import 'dart:async';
import 'dart:collection';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_provider_strategy.dart';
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
/// single-flight deduplication, and per-provider fault isolation ([D-409], [D-1304], [D-1907]).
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
    this.openCodeGoBaseUrl,
    this.openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
    ProviderBaseUrlOverrides? baseUrlOverrides,
  })  : _httpClient = httpClient ?? http.Client(),
        _ownsClient = httpClient == null,
        _redactor = redactor ?? SecretRedactor(),
        _onWarning = onWarning,
        _baseUrlOverrides = baseUrlOverrides ??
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
            );

  static const String defaultOpenAiBaseUrl =
      ProviderEndpointRegistry.defaultOpenAiBaseUrl;
  static const String defaultGeminiBaseUrl =
      ProviderEndpointRegistry.defaultGeminiBaseUrl;
  static const String defaultNousPortalBaseUrl =
      ProviderEndpointRegistry.defaultNousPortalBaseUrl;
  static const String defaultOpenCodeGoBaseUrl =
      ProviderEndpointRegistry.defaultOpenCodeGoBaseUrl;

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
  final String? openCodeGoBaseUrl;
  final String? openAiCompatBaseUrl;
  final ProviderBaseUrlOverrides _baseUrlOverrides;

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
  /// `autoFetch: true` provider at most once in parallel ([D-409], [D-407], [D-3205]).
  Future<List<ModelCatalogEntry>> resolveOptions(ModelPolicy policy) async {
    final providerIds = policy.config.configuredProviderIds;
    final fetchFutures = <Future<List<ModelCatalogEntry>>>[];
    for (final provider in providerIds) {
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
    for (final provider in providerIds) {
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
    final strategy = LlmProviderRegistry.strategyFor(
      provider,
      config: policy.configFor(provider),
    );
    final timeout = strategy.usesLocalTimeout ? localTimeout : cloudTimeout;
    try {
      final entries = await _fetchProvider(strategy, policy).timeout(timeout);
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
    LlmProviderStrategy strategy,
    ModelPolicy policy,
  ) async {
    final request = strategy.buildCatalogRequest(
      policy: policy,
      redactor: _redactor,
      overrides: _baseUrlOverrides,
    );
    final endpoint = request.uri;

    final response = await _httpClient.get(endpoint, headers: request.headers);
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

    return strategy.parseCatalogResponse(decoded);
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
