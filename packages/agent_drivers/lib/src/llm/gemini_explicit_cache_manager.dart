import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:http/http.dart' as http;

import 'gemini_wire_codec.dart';
import 'llm_env_loader.dart';
import 'llm_http_transport.dart';
import 'model_family_catalog.dart';
import 'provider_endpoint_registry.dart';

/// Active Gemini explicit `cachedContents` resource metadata ([D-607], [D-1909]).
class GeminiCachedContentEntry {
  GeminiCachedContentEntry({
    required this.cacheKey,
    required this.resourceName,
    required this.expireTime,
    required this.lastUsedAt,
    this.totalTokenCount,
  });

  final String cacheKey;
  final String resourceName;
  DateTime expireTime;
  DateTime lastUsedAt;
  final int? totalTokenCount;
}

class _PreparedSegment0 {
  _PreparedSegment0({
    required this.cacheKey,
    required this.modelResourceName,
    required this.systemInstruction,
    required this.tools,
  });

  final String cacheKey;
  final String modelResourceName;
  final Map<String, dynamic>? systemInstruction;
  final List<Map<String, dynamic>>? tools;
}

/// Manages Gemini explicit Context Caching (`v1beta/cachedContents`) lifecycle:
/// SHA-256 Segment 0 key derivation, single-flight creation, negative-cache backoff
/// (HTTP 400 -> 5m, HTTP 429 -> 60s), TTL renewal (`PATCH`), LRU eviction (`DELETE`),
/// invalidation on 404/400 fallback, and full cleanup on `dispose` ([D-607], [D-1909]).
class GeminiExplicitCacheManager {
  GeminiExplicitCacheManager({
    required LlmHttpTransport transport,
    required Uri Function() resolveCachedContentsEndpoint,
    required Uri Function(String resourceName)
        resolveCachedContentResourceEndpoint,
    required this.requestTimeout,
    LlmEnvLoader? envLoader,
    bool? enableExplicitCaching,
    Duration? explicitCacheTtl,
    Duration explicitCacheRenewWindow = const Duration(seconds: 60),
    int? explicitCacheMinTokensOverride,
    int maxCachedEntries = 4,
    DateTime Function()? clock,
  })  : _transport = transport,
        _resolveCachedContentsEndpoint = resolveCachedContentsEndpoint,
        _resolveCachedContentResourceEndpoint =
            resolveCachedContentResourceEndpoint,
        _envLoader = envLoader,
        _explicitEnableCaching = enableExplicitCaching,
        _explicitCacheTtl = explicitCacheTtl,
        _explicitCacheRenewWindow = explicitCacheRenewWindow,
        _explicitCacheMinTokensOverride = explicitCacheMinTokensOverride,
        _maxCachedEntries = maxCachedEntries < 1 ? 1 : maxCachedEntries,
        _clock = clock ?? (() => DateTime.now().toUtc());

  static const Duration _defaultExplicitCacheTtl = Duration(seconds: 300);

  final LlmHttpTransport _transport;
  final Uri Function() _resolveCachedContentsEndpoint;
  final Uri Function(String resourceName) _resolveCachedContentResourceEndpoint;
  final Duration requestTimeout;
  final LlmEnvLoader? _envLoader;
  final bool? _explicitEnableCaching;
  final Duration? _explicitCacheTtl;
  final Duration _explicitCacheRenewWindow;
  final int? _explicitCacheMinTokensOverride;
  final int _maxCachedEntries;
  final DateTime Function() _clock;

  final Map<String, GeminiCachedContentEntry> _cacheEntries =
      <String, GeminiCachedContentEntry>{};
  final Map<String, Future<GeminiCachedContentEntry?>> _inFlightCreates =
      <String, Future<GeminiCachedContentEntry?>>{};
  final Map<String, DateTime> _rejectedKeys = <String, DateTime>{};

  DateTime _now() => _clock().toUtc();

  /// Resolves or creates a `cachedContents` entry for [request]'s Segment 0 prefix.
  Future<GeminiCachedContentEntry?> resolveOrCreate(
    LlmChatRequest request, {
    required String apiKey,
    CancellationToken? cancelToken,
  }) async {
    if (!_isExplicitCachingEnabled()) {
      return null;
    }

    final prepared = _prepareSegment0(request);
    if (prepared == null) {
      return null;
    }

    final now = _now();
    final rejectedUntil = _rejectedKeys[prepared.cacheKey];
    if (rejectedUntil != null) {
      if (now.isBefore(rejectedUntil)) {
        return null;
      }
      _rejectedKeys.remove(prepared.cacheKey);
    }

    final existing = _cacheEntries[prepared.cacheKey];
    if (existing != null) {
      if (now.isBefore(existing.expireTime)) {
        existing.lastUsedAt = now;
        final ttl = _resolveCacheTtl();
        final renewWindow = _resolveRenewWindow(ttl);
        final renewThreshold = existing.expireTime.subtract(renewWindow);
        if (!now.isBefore(renewThreshold)) {
          await _renewCachedContent(
            entry: existing,
            apiKey: apiKey,
            ttl: ttl,
            cancelToken: cancelToken,
          );
        }
        return existing;
      }
      _cacheEntries.remove(prepared.cacheKey);
    }

    final inFlight = _inFlightCreates[prepared.cacheKey];
    if (inFlight != null) {
      return await inFlight;
    }

    final ttl = _resolveCacheTtl();
    final createFuture = _createCachedContent(
      prepared: prepared,
      apiKey: apiKey,
      ttl: ttl,
      cancelToken: cancelToken,
    );
    _inFlightCreates[prepared.cacheKey] = createFuture;
    try {
      return await createFuture;
    } finally {
      if (identical(_inFlightCreates[prepared.cacheKey], createFuture)) {
        _inFlightCreates.remove(prepared.cacheKey);
      }
    }
  }

  /// Invalidates [cacheKey] if it currently points to [expectedResourceName] (or unconditionally if null).
  void invalidateKey(String cacheKey, {String? expectedResourceName}) {
    if (expectedResourceName == null ||
        _cacheEntries[cacheKey]?.resourceName == expectedResourceName) {
      _cacheEntries.remove(cacheKey);
    }
  }

  /// Best-effort deletes all active explicit cache resources when [apiKey] is available.
  Future<void> dispose({required String? apiKey}) async {
    final entries = _cacheEntries.values.toList(growable: false);
    _cacheEntries.clear();
    _rejectedKeys.clear();

    if (apiKey != null && entries.isNotEmpty) {
      await Future.wait<void>(
        entries.map(
          (entry) => _deleteCachedContentBestEffort(entry.resourceName, apiKey),
        ),
      );
    }
  }

  /// Clears in-memory cache state synchronously without issuing network calls.
  void clear() {
    _cacheEntries.clear();
    _rejectedKeys.clear();
  }

  int _effectiveMinCacheTokens(String modelName) {
    return _explicitCacheMinTokensOverride ??
        ModelFamilyCatalog.lookupGeminiMinCacheTokens(modelName);
  }

  bool _isExplicitCachingEnabled() {
    if (_explicitEnableCaching != null) {
      return _explicitEnableCaching;
    }
    final envValue = ProviderEndpointRegistry.resolveEnv(
      'GEMINI_EXPLICIT_CACHE',
      envLoader: _envLoader,
    );
    if (envValue != null) {
      final normalized = envValue.trim().toLowerCase();
      if (normalized == '0' ||
          normalized == 'false' ||
          normalized == 'off' ||
          normalized == 'no') {
        return false;
      }
      return true;
    }
    return true;
  }

  Duration _resolveCacheTtl() {
    if (_explicitCacheTtl != null) {
      return _explicitCacheTtl;
    }
    final envValue = ProviderEndpointRegistry.resolveEnv(
      'GEMINI_EXPLICIT_CACHE_TTL_SECONDS',
      envLoader: _envLoader,
    );
    if (envValue != null) {
      final parsed = int.tryParse(envValue.trim());
      if (parsed != null && parsed > 0) {
        return Duration(seconds: parsed.clamp(60, 3600));
      }
    }
    return _defaultExplicitCacheTtl;
  }

  Duration _resolveRenewWindow(Duration ttl) {
    if (ttl <= _explicitCacheRenewWindow) {
      return Duration(seconds: ttl.inSeconds ~/ 3);
    }
    return _explicitCacheRenewWindow;
  }

  _PreparedSegment0? _prepareSegment0(LlmChatRequest request) {
    final systemInstruction = GeminiWireCodec.extractSystemInstruction(request);
    final tools = GeminiWireCodec.extractTools(request);
    if (systemInstruction == null && tools == null) {
      return null;
    }

    final cleanModel =
        ModelFamilyCatalog.cleanGeminiModelName(request.model.modelName);
    final minTokens = _effectiveMinCacheTokens(cleanModel);
    final segment0Payload = <String, dynamic>{
      'systemInstruction': ?systemInstruction,
      'tools': ?tools,
    };
    final segment0Json = jsonEncode(segment0Payload);
    final estimatedTokens = (utf8.encode(segment0Json).length + 3) ~/ 4;
    if (estimatedTokens < minTokens) {
      return null;
    }

    final modelResourceName = 'models/$cleanModel';
    final keyPayload = <String, dynamic>{
      'model': modelResourceName,
      'systemInstruction': ?systemInstruction,
      'tools': ?tools,
    };
    final cacheKey =
        sha256.convert(utf8.encode(jsonEncode(keyPayload))).toString();

    return _PreparedSegment0(
      cacheKey: cacheKey,
      modelResourceName: modelResourceName,
      systemInstruction: systemInstruction,
      tools: tools,
    );
  }

  Future<GeminiCachedContentEntry?> _createCachedContent({
    required _PreparedSegment0 prepared,
    required String apiKey,
    required Duration ttl,
    CancellationToken? cancelToken,
  }) async {
    if (cancelToken?.isCancelled ?? false) {
      throw const LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.ecancelled,
          reason: 'CANCELLED',
          message: 'LLM request cancelled before cachedContents creation.',
          recoverable: true,
        ),
      );
    }

    final endpoint = _resolveCachedContentsEndpoint();
    final body = <String, dynamic>{
      'model': prepared.modelResourceName,
      if (prepared.systemInstruction != null)
        'systemInstruction': prepared.systemInstruction,
      if (prepared.tools != null) 'tools': prepared.tools,
      'ttl': '${ttl.inSeconds}s',
    };
    final httpRequest = http.Request('POST', endpoint)
      ..headers.addAll(<String, String>{
        'Content-Type': 'application/json',
        'x-goog-api-key': apiKey,
      })
      ..body = jsonEncode(body);

    try {
      final response = await _transport.sendRaw(
        httpRequest,
        cancelToken: cancelToken,
        timeout: requestTimeout,
      );
      if (response.statusCode < 200 || response.statusCode >= 300) {
        await _transport.drainQuietly(response);
        if (response.statusCode == 400) {
          _rejectedKeys[prepared.cacheKey] =
              _now().add(const Duration(minutes: 5));
        } else if (response.statusCode == 429) {
          _rejectedKeys[prepared.cacheKey] =
              _now().add(const Duration(seconds: 60));
        }
        return null;
      }

      final rawJson = await response.stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(const Duration(seconds: 10));
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        return null;
      }
      final name = decoded['name'];
      if (name is! String || name.trim().isEmpty) {
        return null;
      }
      final now = _now();
      final expireStr = decoded['expireTime'];
      final parsedExpire = expireStr is String
          ? DateTime.tryParse(expireStr)?.toUtc()
          : null;
      final expireTime = parsedExpire ?? now.add(ttl);
      int? totalTokenCount;
      final usage = decoded['usageMetadata'];
      if (usage is Map) {
        totalTokenCount = (usage['totalTokenCount'] as num?)?.toInt();
      }

      final entry = GeminiCachedContentEntry(
        cacheKey: prepared.cacheKey,
        resourceName: name.trim(),
        expireTime: expireTime,
        lastUsedAt: now,
        totalTokenCount: totalTokenCount,
      );
      _cacheEntries[prepared.cacheKey] = entry;
      _evictLruIfNeeded(apiKey, keepKey: prepared.cacheKey);
      return entry;
    } on LlmDriverException catch (e) {
      if (e.error.code == SyscallErrorCode.ecancelled ||
          (cancelToken?.isCancelled ?? false)) {
        rethrow;
      }
      return null;
    } catch (_) {
      if (cancelToken?.isCancelled ?? false) {
        throw const LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'LLM request cancelled during cachedContents creation.',
            recoverable: true,
          ),
        );
      }
      return null;
    }
  }

  Future<void> _renewCachedContent({
    required GeminiCachedContentEntry entry,
    required String apiKey,
    required Duration ttl,
    CancellationToken? cancelToken,
  }) async {
    final endpoint = _resolveCachedContentResourceEndpoint(entry.resourceName);
    final httpRequest = http.Request('PATCH', endpoint)
      ..headers.addAll(<String, String>{
        'Content-Type': 'application/json',
        'x-goog-api-key': apiKey,
      })
      ..body = jsonEncode(<String, dynamic>{
        'ttl': '${ttl.inSeconds}s',
      });

    final patchTimeout = requestTimeout < const Duration(seconds: 10)
        ? requestTimeout
        : const Duration(seconds: 10);

    try {
      final response = await _transport.sendRaw(
        httpRequest,
        cancelToken: cancelToken,
        timeout: patchTimeout,
      );
      if (response.statusCode >= 200 && response.statusCode < 300) {
        final rawJson = await response.stream
            .transform(const Utf8Decoder(allowMalformed: true))
            .join()
            .timeout(const Duration(seconds: 5));
        final decoded = jsonDecode(rawJson);
        final now = _now();
        DateTime? parsedExpire;
        if (decoded is Map && decoded['expireTime'] is String) {
          parsedExpire =
              DateTime.tryParse(decoded['expireTime'] as String)?.toUtc();
        }
        entry.expireTime = parsedExpire ?? now.add(ttl);
      } else {
        await _transport.drainQuietly(response);
      }
    } on LlmDriverException catch (e) {
      if (e.error.code == SyscallErrorCode.ecancelled ||
          (cancelToken?.isCancelled ?? false)) {
        rethrow;
      }
      // Best-effort renewal failure is swallowed; existing entry will be tried.
    } catch (_) {
      if (cancelToken?.isCancelled ?? false) {
        throw const LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'LLM request cancelled during cachedContents renewal.',
            recoverable: true,
          ),
        );
      }
      // Best-effort renewal failure is swallowed; existing entry will be tried.
    }
  }

  void _evictLruIfNeeded(String apiKey, {required String keepKey}) {
    while (_cacheEntries.length > _maxCachedEntries) {
      GeminiCachedContentEntry? oldest;
      for (final candidate in _cacheEntries.values) {
        if (candidate.cacheKey == keepKey && _cacheEntries.length > 1) {
          continue;
        }
        if (oldest == null ||
            candidate.lastUsedAt.isBefore(oldest.lastUsedAt)) {
          oldest = candidate;
        }
      }
      if (oldest == null) {
        break;
      }
      _cacheEntries.remove(oldest.cacheKey);
      unawaited(_deleteCachedContentBestEffort(oldest.resourceName, apiKey));
    }
  }

  Future<void> _deleteCachedContentBestEffort(
    String resourceName,
    String apiKey,
  ) async {
    try {
      final endpoint = _resolveCachedContentResourceEndpoint(resourceName);
      final httpRequest = http.Request('DELETE', endpoint)
        ..headers['x-goog-api-key'] = apiKey;
      final response = await _transport.sendRaw(
        httpRequest,
        timeout: const Duration(seconds: 3),
      );
      await _transport.drainQuietly(
        response,
        timeout: const Duration(seconds: 2),
      );
    } catch (_) {
      // Best-effort cleanup ignores network/timeout errors.
    }
  }
}
