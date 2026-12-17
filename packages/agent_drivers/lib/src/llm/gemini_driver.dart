import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'gemini_explicit_cache_manager.dart';
import 'gemini_wire_codec.dart';
import 'llm_env_loader.dart';
import 'llm_http_transport.dart';
import 'model_family_catalog.dart';
import 'provider_endpoint_registry.dart';

export 'gemini_explicit_cache_manager.dart'
    show GeminiCachedContentEntry, GeminiExplicitCacheManager;
export 'gemini_wire_codec.dart' show GeminiWireCodec;

/// Google AI Studio (`v1beta`) native REST driver for Gemini ([D-402], [D-404], [D-607], [D-1304], [D-1909]).
///
/// Delegates explicit Context Caching (`v1beta/cachedContents`) to [GeminiExplicitCacheManager]
/// and request/response wire encoding & SSE decoding to [GeminiWireCodec], while orchestrating
/// the 1-time transparent fallback retry when a cached resource returns HTTP 404 or 400.
class GeminiDriver implements LlmDriver {
  GeminiDriver({
    String? baseUrl,
    String? apiKey,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    this.requestTimeout = const Duration(seconds: 120),
    bool? enableExplicitCaching,
    Duration? explicitCacheTtl,
    Duration explicitCacheRenewWindow = const Duration(seconds: 60),
    int? explicitCacheMinTokensOverride,
    int maxCachedEntries = 4,
    DateTime Function()? clock,
  })  : _explicitBaseUrl = baseUrl,
        _explicitApiKey = apiKey,
        _envLoader = envLoader,
        _redactor = redactor ?? envLoader?.redactor ?? SecretRedactor(),
        _httpClientInit = httpClient,
        _explicitEnableCaching = enableExplicitCaching,
        _explicitCacheTtl = explicitCacheTtl,
        _explicitCacheRenewWindow = explicitCacheRenewWindow,
        _explicitCacheMinTokensOverride = explicitCacheMinTokensOverride,
        _maxCachedEntries = maxCachedEntries < 1 ? 1 : maxCachedEntries,
        _clock = clock ?? (() => DateTime.now().toUtc()) {
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      _redactor.registerSecret(apiKey);
    }
  }

  static const String defaultBaseUrl =
      ProviderEndpointRegistry.defaultGeminiBaseUrl;

  final String? _explicitBaseUrl;
  final String? _explicitApiKey;
  final LlmEnvLoader? _envLoader;
  final SecretRedactor _redactor;
  final http.Client? _httpClientInit;
  final Duration requestTimeout;
  final bool? _explicitEnableCaching;
  final Duration? _explicitCacheTtl;
  final Duration _explicitCacheRenewWindow;
  final int? _explicitCacheMinTokensOverride;
  final int _maxCachedEntries;
  final DateTime Function() _clock;

  late final LlmHttpTransport _transport = LlmHttpTransport(
    providerDisplayName: 'Gemini',
    httpClient: _httpClientInit,
    redactor: _redactor,
    requestTimeout: requestTimeout,
  );

  late final GeminiExplicitCacheManager _cacheManager =
      GeminiExplicitCacheManager(
    transport: _transport,
    resolveCachedContentsEndpoint: resolveCachedContentsEndpoint,
    resolveCachedContentResourceEndpoint: resolveCachedContentResourceEndpoint,
    requestTimeout: requestTimeout,
    envLoader: _envLoader,
    enableExplicitCaching: _explicitEnableCaching,
    explicitCacheTtl: _explicitCacheTtl,
    explicitCacheRenewWindow: _explicitCacheRenewWindow,
    explicitCacheMinTokensOverride: _explicitCacheMinTokensOverride,
    maxCachedEntries: _maxCachedEntries,
    clock: _clock,
  );

  @override
  LlmProviderId get providerId => LlmProviderId.gemini;

  /// Resolves the model-specific minimum token threshold for explicit Context Caching ([D-607], [D-1907]).
  static int resolveMinCacheTokens(String modelName) {
    return ModelFamilyCatalog.lookupGeminiMinCacheTokens(modelName);
  }

  /// Recursively strips JSON Schema keys unsupported by Gemini `functionDeclarations` ([D-404]).
  static Object? sanitizeSchemaForGemini(Object? schema) {
    return GeminiWireCodec.sanitizeSchemaForGemini(schema);
  }

  String _resolveRawBaseUrl() {
    return ProviderEndpointRegistry.resolveRawBaseUrl(
          LlmProviderId.gemini,
          explicitBaseUrl: _explicitBaseUrl,
          envLoader: _envLoader,
        ) ??
        defaultBaseUrl;
  }

  /// Resolves the `v1beta/cachedContents` collection endpoint URI without any `?key=` query parameter.
  Uri resolveCachedContentsEndpoint() {
    return ProviderEndpointRegistry.normalizeGeminiCachedContentsUri(
      _resolveRawBaseUrl(),
    );
  }

  /// Resolves the `v1beta/{resourceName}` cachedContent resource endpoint URI without any `?key=` query parameter.
  Uri resolveCachedContentResourceEndpoint(String resourceName) {
    return ProviderEndpointRegistry.normalizeGeminiCachedContentResourceUri(
      _resolveRawBaseUrl(),
      resourceName,
    );
  }

  /// Resolves the `v1beta` generate endpoint URI without any `?key=` query parameter.
  Uri resolveEndpoint(String modelName, {required bool stream}) {
    return ProviderEndpointRegistry.normalizeGeminiGenerateUri(
      _resolveRawBaseUrl(),
      modelName,
      stream: stream,
    );
  }

  String? _resolveApiKey() {
    return ProviderEndpointRegistry.resolveApiKey(
      LlmProviderId.gemini,
      explicitApiKey: _explicitApiKey,
      envLoader: _envLoader,
      redactor: _redactor,
    );
  }

  /// Projects [LlmChatRequest] into Gemini `v1beta` JSON request payload ([D-404], [D-607]).
  Map<String, dynamic> buildRequestBody(
    LlmChatRequest request, {
    String? cachedContentName,
  }) {
    return GeminiWireCodec.buildRequestBody(
      request,
      cachedContentName: cachedContentName,
    );
  }

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    if (request.model.provider != providerId) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PROVIDER_MISMATCH',
          message: 'GeminiDriver received model for ${request.model.provider.id}.',
        ),
      );
    }

    if (cancelToken?.isCancelled ?? false) {
      throw const LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'LLM request cancelled before dispatch.',
          recoverable: true,
        ),
      );
    }

    final apiKey = _resolveApiKey();
    if (apiKey == null) {
      throw const LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'MISSING_API_KEY',
          message: 'GEMINI_API_KEY (or GOOGLE_API_KEY) is not configured for gemini.',
          recoverable: true,
          hint: 'Set GEMINI_API_KEY or GOOGLE_API_KEY in environment or .agent_os/.env.',
        ),
      );
    }

    final cacheEntry = await _cacheManager.resolveOrCreate(
      request,
      apiKey: apiKey,
      cancelToken: cancelToken,
    );

    final endpoint = resolveEndpoint(
      request.model.modelName,
      stream: request.stream,
    );
    final endpointStr = endpoint.toString();

    final stopwatch = Stopwatch()..start();
    var response = await _sendGenerateRequest(
      endpoint: endpoint,
      endpointStr: endpointStr,
      apiKey: apiKey,
      request: request,
      cachedContentName: cacheEntry?.resourceName,
      cancelToken: cancelToken,
    );

    // Transparent 1-time fallback if the referenced cachedContent expired or was rejected (404 / 400).
    if (cacheEntry != null &&
        (response.statusCode == 404 || response.statusCode == 400)) {
      await _transport.drainQuietly(response);
      _cacheManager.invalidateKey(
        cacheEntry.cacheKey,
        expectedResourceName: cacheEntry.resourceName,
      );
      response = await _sendGenerateRequest(
        endpoint: endpoint,
        endpointStr: endpointStr,
        apiKey: apiKey,
        request: request,
        cachedContentName: null,
        cancelToken: cancelToken,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final errorBody = await _transport.readErrorBody(response);
      throw _transport.mapHttpError(
        statusCode: response.statusCode,
        errorBody: errorBody,
        endpointStr: endpointStr,
        unauthorizedReason: 'AUTH_FAILED',
        hasImageInput: request.hasImageInput,
        preflightVisionCapability: request.preflightVisionCapability,
      );
    }

    if (!request.stream) {
      yield* GeminiWireCodec.parseNonStreamingResponse(
        response.stream,
        redactor: _redactor,
        stopwatch: stopwatch,
        endpointStr: endpointStr,
      );
      return;
    }

    yield* GeminiWireCodec.parseSseStream(
      response.stream,
      transport: _transport,
      redactor: _redactor,
      stopwatch: stopwatch,
      endpointStr: endpointStr,
      cancelToken: cancelToken,
    );
  }

  Future<http.StreamedResponse> _sendGenerateRequest({
    required Uri endpoint,
    required String endpointStr,
    required String apiKey,
    required LlmChatRequest request,
    required String? cachedContentName,
    CancellationToken? cancelToken,
  }) {
    final httpRequest = http.Request('POST', endpoint)
      ..headers.addAll(<String, String>{
        'Content-Type': 'application/json',
        'Accept': request.stream
            ? 'text/event-stream, application/json'
            : 'application/json',
        'x-goog-api-key': apiKey,
      })
      ..body = jsonEncode(
        buildRequestBody(request, cachedContentName: cachedContentName),
      );
    return _transport.send(
      httpRequest,
      cancelToken: cancelToken,
      endpointStr: endpointStr,
    );
  }

  /// Best-effort deletes all active explicit cache resources and closes the HTTP client if owned ([D-607]).
  Future<void> dispose() async {
    await _cacheManager.dispose(apiKey: _resolveApiKey());
    _transport.close();
  }

  /// Releases the internal HTTP client if owned by this driver.
  void close() {
    _cacheManager.clear();
    _transport.close();
  }
}
