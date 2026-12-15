import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_http_transport.dart';
import 'provider_endpoint_registry.dart';
import 'reasoning_effort_mapper.dart';

final class _OllamaModelShowCacheEntry {
  _OllamaModelShowCacheEntry({
    this.showPayload,
    this.positiveExpiresAtUtc,
    this.thinkingNegativeUntilUtc,
  });

  Map<String, dynamic>? showPayload;
  DateTime? positiveExpiresAtUtc;
  DateTime? thinkingNegativeUntilUtc;
}

/// Shared Ollama `POST /api/show` metadata client and dual-contract cache ([D-1305]).
///
/// Reconciles two distinct contracts without duplicate HTTP probes:
/// - **[D-204] Context Window Resolution (`fetchShowForContextWindow`)**:
///   Reuses unexpired 10-minute positive `showPayload` cache (`0` extra HTTP),
///   **never consults** the 30-second thinking negative cache, and does not
///   persist failures into `showPayload` so subsequent context window probes
///   retry immediately.
/// - **[D-1005] Thinking Capability Resolution (`resolveThinkingCapability`)**:
///   Reuses unexpired 10-minute positive `showPayload` cache (`0` extra HTTP),
///   honors the 30-second negative cache on failures or missing `thinking`
///   fields, and is never called when `request.reasoningEffort == null`.
class OllamaMetadataClient {
  OllamaMetadataClient({
    http.Client? httpClient,
    SecretRedactor? redactor,
    DateTime Function()? clock,
    this.positiveCacheTtl = defaultPositiveCacheTtl,
    this.negativeThinkingCacheTtl = defaultNegativeThinkingCacheTtl,
    this.defaultTimeout = defaultProbeTimeout,
  })  : _transport = LlmHttpTransport(
          providerDisplayName: 'Ollama',
          httpClient: httpClient,
          redactor: redactor,
          requestTimeout: defaultTimeout,
        ),
        _clock = clock ?? (() => DateTime.now().toUtc());

  /// Positive `/api/show` payload TTL ([D-1005], [D-1305]).
  static const Duration defaultPositiveCacheTtl = Duration(minutes: 10);

  /// Negative `/api/show` thinking capability TTL ([D-1005], [D-1305]).
  static const Duration defaultNegativeThinkingCacheTtl = Duration(seconds: 30);

  /// Default timeout for `/api/show` metadata probes ([D-1005]).
  static const Duration defaultProbeTimeout = Duration(seconds: 5);

  final LlmHttpTransport _transport;
  final DateTime Function() _clock;
  final Duration positiveCacheTtl;
  final Duration negativeThinkingCacheTtl;
  final Duration defaultTimeout;

  final Map<(String, String), _OllamaModelShowCacheEntry> _cache =
      <(String, String), _OllamaModelShowCacheEntry>{};

  DateTime _nowUtc() => _clock().toUtc();

  static (String, String) _cacheKey(Uri baseUri, String modelName) {
    final normalizedRoot =
        ProviderEndpointRegistry.normalizeOllamaRootUri(baseUri.toString());
    return (normalizedRoot.toString(), modelName.trim().toLowerCase());
  }

  /// Synchronously returns a warm, unexpired positive [OllamaThinkingCapability]
  /// for `(baseUri, modelName)`, or `null` if uncached/expired/missing.
  /// Never performs HTTP ([D-1004], [D-1005]).
  OllamaThinkingCapability? cachedThinkingCapability(
    Uri baseUri,
    String modelName,
  ) {
    final key = _cacheKey(baseUri, modelName);
    final entry = _cache[key];
    if (entry == null) {
      return null;
    }
    final now = _nowUtc();
    final expiresAt = entry.positiveExpiresAtUtc;
    final payload = entry.showPayload;
    if (payload == null || expiresAt == null || !now.isBefore(expiresAt)) {
      return null;
    }
    return OllamaThinkingCapability.tryParseShowPayload(payload);
  }

  /// Fetches `/api/show` JSON payload for [ContextWindowResolver] ([D-204], [D-1305]).
  ///
  /// - Returns cached `showPayload` with `0` HTTP calls when unexpired.
  /// - **Never consults** `thinkingNegativeUntilUtc`.
  /// - On 2xx JSON object: stores `showPayload`, sets `positiveExpiresAtUtc = now + 10m`,
  ///   and clears `thinkingNegativeUntilUtc = null`.
  /// - On non-2xx or transport error: does NOT store `showPayload` (ensuring immediate
  ///   retry on the next context-window probe), while recording `thinkingNegativeUntilUtc`
  ///   so the thinking-capability path avoids redundant back-to-back failing probes.
  Future<Map<String, dynamic>?> fetchShowForContextWindow(
    Uri baseUri,
    String modelName, {
    Map<String, String>? headers,
    Duration? timeout,
    CancellationToken? cancelToken,
  }) async {
    final key = _cacheKey(baseUri, modelName);
    final now = _nowUtc();
    final existing = _cache[key];
    if (existing != null &&
        existing.showPayload != null &&
        existing.positiveExpiresAtUtc != null &&
        now.isBefore(existing.positiveExpiresAtUtc!)) {
      return existing.showPayload;
    }

    final payload = await _executeShowProbe(
      baseUri: baseUri,
      modelName: modelName,
      headers: headers,
      timeout: timeout ?? defaultTimeout,
      cancelToken: cancelToken,
    );

    final afterNow = _nowUtc();
    if (payload != null) {
      _cache[key] = _OllamaModelShowCacheEntry(
        showPayload: payload,
        positiveExpiresAtUtc: afterNow.add(positiveCacheTtl),
        thinkingNegativeUntilUtc: null,
      );
      return payload;
    }

    // Do NOT populate showPayload on failure ([D-204]); only record thinking negative TTL.
    final entry = _cache.putIfAbsent(key, _OllamaModelShowCacheEntry.new);
    entry.showPayload = null;
    entry.positiveExpiresAtUtc = null;
    entry.thinkingNegativeUntilUtc = afterNow.add(negativeThinkingCacheTtl);
    return null;
  }

  /// Resolves [OllamaThinkingCapability] for [OllamaDriver] ([D-1005], [D-1305]).
  ///
  /// - Honors `thinkingNegativeUntilUtc` (30s negative cache, `0` HTTP).
  /// - Reuses unexpired `showPayload` cached by either `ContextWindowResolver` or
  ///   prior `OllamaDriver` calls (`0` HTTP).
  /// - Otherwise issues a single `POST /api/show` and updates the positive (10m)
  ///   and/or thinking-negative (30s) cache entries.
  Future<OllamaThinkingCapability?> resolveThinkingCapability(
    Uri baseUri,
    String modelName, {
    Map<String, String>? headers,
    Duration? timeout,
    CancellationToken? cancelToken,
  }) async {
    final key = _cacheKey(baseUri, modelName);
    final now = _nowUtc();
    final existing = _cache[key];

    if (existing != null) {
      // 1. Active 30s negative thinking cache -> 0 HTTP.
      final negUntil = existing.thinkingNegativeUntilUtc;
      if (negUntil != null && now.isBefore(negUntil)) {
        return null;
      }

      // 2. Active 10m positive showPayload cache -> 0 HTTP.
      final posUntil = existing.positiveExpiresAtUtc;
      final cachedPayload = existing.showPayload;
      if (cachedPayload != null &&
          posUntil != null &&
          now.isBefore(posUntil)) {
        final parsed =
            OllamaThinkingCapability.tryParseShowPayload(cachedPayload);
        if (parsed != null) {
          return parsed;
        }
        // Payload was freshly cached (e.g. by ContextWindowResolver) and has no
        // `thinking` field. Avoid re-issuing /api/show in the same turn; apply 30s
        // thinking negative TTL unless we already expired a prior negative TTL.
        if (negUntil == null) {
          existing.thinkingNegativeUntilUtc = now.add(negativeThinkingCacheTtl);
          return null;
        }
      }
    }

    final payload = await _executeShowProbe(
      baseUri: baseUri,
      modelName: modelName,
      headers: headers,
      timeout: timeout ?? defaultTimeout,
      cancelToken: cancelToken,
    );

    final afterNow = _nowUtc();
    if (payload != null) {
      final parsed = OllamaThinkingCapability.tryParseShowPayload(payload);
      _cache[key] = _OllamaModelShowCacheEntry(
        showPayload: payload,
        positiveExpiresAtUtc: afterNow.add(positiveCacheTtl),
        thinkingNegativeUntilUtc:
            parsed == null ? afterNow.add(negativeThinkingCacheTtl) : null,
      );
      return parsed;
    }

    final entry = _cache.putIfAbsent(key, _OllamaModelShowCacheEntry.new);
    entry.showPayload = null;
    entry.positiveExpiresAtUtc = null;
    entry.thinkingNegativeUntilUtc = afterNow.add(negativeThinkingCacheTtl);
    return null;
  }

  /// Synchronously returns a warm, unexpired positive [VisionCapability]
  /// from `showPayload['capabilities']` without issuing HTTP or consulting
  /// `thinkingNegativeUntilUtc` ([D-1712]).
  VisionCapability cachedVisionCapability(
    Uri baseUri,
    String modelName,
  ) {
    final key = _cacheKey(baseUri, modelName);
    final entry = _cache[key];
    if (entry == null) {
      return VisionCapability.unknown;
    }
    final now = _nowUtc();
    final expiresAt = entry.positiveExpiresAtUtc;
    final payload = entry.showPayload;
    if (payload == null || expiresAt == null || !now.isBefore(expiresAt)) {
      return VisionCapability.unknown;
    }
    return _parseVisionCapabilityFromShowPayload(payload);
  }

  /// Resolves [VisionCapability] for an Ollama model from `/api/show` ([D-1712]).
  ///
  /// - **Never consults** `thinkingNegativeUntilUtc` so non-thinking vision models
  ///   (e.g. `gemma3`, `llava`) reuse the unexpired 10-minute `showPayload` cache
  ///   with `0` extra HTTP calls.
  /// - Issues a single `POST /api/show` only when `showPayload` is absent or expired.
  /// - On transport/non-2xx failure, does NOT pollute `showPayload` and returns
  ///   [VisionCapability.unknown].
  Future<VisionCapability> resolveVisionCapability(
    Uri baseUri,
    String modelName, {
    Map<String, String>? headers,
    Duration? timeout,
    CancellationToken? cancelToken,
  }) async {
    final key = _cacheKey(baseUri, modelName);
    final now = _nowUtc();
    final existing = _cache[key];
    if (existing != null &&
        existing.showPayload != null &&
        existing.positiveExpiresAtUtc != null &&
        now.isBefore(existing.positiveExpiresAtUtc!)) {
      return _parseVisionCapabilityFromShowPayload(existing.showPayload!);
    }

    final payload = await _executeShowProbe(
      baseUri: baseUri,
      modelName: modelName,
      headers: headers,
      timeout: timeout ?? defaultTimeout,
      cancelToken: cancelToken,
    );

    final afterNow = _nowUtc();
    if (payload != null) {
      final entry = _cache.putIfAbsent(key, _OllamaModelShowCacheEntry.new);
      entry.showPayload = payload;
      entry.positiveExpiresAtUtc = afterNow.add(positiveCacheTtl);
      return _parseVisionCapabilityFromShowPayload(payload);
    }

    return VisionCapability.unknown;
  }

  static VisionCapability _parseVisionCapabilityFromShowPayload(
    Map<String, dynamic> payload,
  ) {
    final capabilities = payload['capabilities'];
    if (capabilities is List) {
      return capabilities.contains('vision')
          ? VisionCapability.supported
          : VisionCapability.unsupported;
    }
    return VisionCapability.unknown;
  }

  /// Clears all cached `/api/show` entries ([D-1305]).
  void invalidateAll() {
    _cache.clear();
  }

  /// Clears the cached `/api/show` entry for `(baseUri, modelName)`.
  void invalidate(Uri baseUri, String modelName) {
    _cache.remove(_cacheKey(baseUri, modelName));
  }

  /// Releases the internal HTTP client if owned by this metadata client.
  void close() {
    _transport.close();
  }

  Future<Map<String, dynamic>?> _executeShowProbe({
    required Uri baseUri,
    required String modelName,
    Map<String, String>? headers,
    required Duration timeout,
    CancellationToken? cancelToken,
  }) async {
    final normalizedRoot =
        ProviderEndpointRegistry.normalizeOllamaRootUri(baseUri.toString());
    final showUri = ProviderEndpointRegistry.appendPath(
      normalizedRoot,
      '/api/show',
    );
    final showRequest = http.Request('POST', showUri)
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = 'application/json'
      ..body = jsonEncode(<String, dynamic>{'model': modelName});
    if (headers != null && headers.isNotEmpty) {
      showRequest.headers.addAll(headers);
    }

    try {
      final response = await _transport.sendRaw(
        showRequest,
        cancelToken: cancelToken,
        timeout: timeout,
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final rawBody = await response.stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .join()
            .timeout(timeout);
        final decoded = jsonDecode(rawBody);
        if (decoded is Map) {
          return Map<String, dynamic>.from(decoded);
        }
        return null;
      }
      await _transport.drainQuietly(
        response,
        timeout: const Duration(seconds: 2),
      );
      return null;
    } on LlmDriverException catch (e) {
      if (e.error.code == SyscallErrorCode.ecancelled) {
        rethrow;
      }
      return null;
    } catch (_) {
      return null;
    }
  }
}
