import 'dart:async';
import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import 'llm_env_loader.dart';
import 'llm_http_transport.dart';
import 'llm_sse_decoder.dart';
import 'ollama_metadata_client.dart';
import 'provider_endpoint_registry.dart';
import 'reasoning_effort_mapper.dart';

/// Native `/api/chat` NDJSON streaming driver for `local-ollama` and `ollama-cloud` ([D-008], OM-07, [D-1305]).
class OllamaDriver implements LlmDriver {
  OllamaDriver({
    required this.providerId,
    String? baseUrl,
    String? apiKey,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    OllamaMetadataClient? metadataClient,
    this.keepAlive = '15m',
    this.requestTimeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  })  : assert(
          providerId == LlmProviderId.localOllama ||
              providerId == LlmProviderId.ollamaCloud,
          'OllamaDriver supports only local-ollama and ollama-cloud.',
        ),
        _explicitBaseUrl = baseUrl,
        _explicitApiKey = apiKey,
        _envLoader = envLoader,
        _redactor = redactor ?? envLoader?.redactor ?? SecretRedactor() {
    if (apiKey != null && apiKey.trim().isNotEmpty) {
      _redactor.registerSecret(apiKey);
    }
    _transport = LlmHttpTransport(
      providerDisplayName: 'Ollama',
      httpClient: httpClient,
      redactor: _redactor,
      requestTimeout: requestTimeout,
    );
    _metadataClient = metadataClient ??
        OllamaMetadataClient(
          httpClient: _transport.httpClient,
          redactor: _redactor,
          clock: clock,
          positiveCacheTtl: positiveShowCacheTtl,
          negativeThinkingCacheTtl: negativeShowCacheTtl,
          defaultTimeout: showProbeTimeout,
        );
  }

  /// Creates a driver targeting `local-ollama`.
  factory OllamaDriver.local({
    String? baseUrl,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    OllamaMetadataClient? metadataClient,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  }) {
    return OllamaDriver(
      providerId: LlmProviderId.localOllama,
      baseUrl: baseUrl,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      metadataClient: metadataClient,
      keepAlive: keepAlive,
      requestTimeout: requestTimeout,
      clock: clock,
    );
  }

  /// Creates a driver targeting `ollama-cloud`.
  factory OllamaDriver.cloud({
    String? baseUrl,
    String? apiKey,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    http.Client? httpClient,
    OllamaMetadataClient? metadataClient,
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  }) {
    return OllamaDriver(
      providerId: LlmProviderId.ollamaCloud,
      baseUrl: baseUrl,
      apiKey: apiKey,
      envLoader: envLoader,
      redactor: redactor,
      httpClient: httpClient,
      metadataClient: metadataClient,
      keepAlive: keepAlive,
      requestTimeout: requestTimeout,
      clock: clock,
    );
  }

  static const String defaultLocalBaseUrl =
      ProviderEndpointRegistry.defaultLocalOllamaBaseUrl;
  static const String defaultCloudBaseUrl =
      ProviderEndpointRegistry.defaultOllamaCloudBaseUrl;

  /// Positive `/api/show` capability cache TTL ([D-1005]).
  static const Duration positiveShowCacheTtl =
      OllamaMetadataClient.defaultPositiveCacheTtl;

  /// Negative `/api/show` failure cache TTL ([D-1005]).
  static const Duration negativeShowCacheTtl =
      OllamaMetadataClient.defaultNegativeThinkingCacheTtl;

  /// Maximum timeout for `/api/show` capability probes ([D-1005]).
  static const Duration showProbeTimeout =
      OllamaMetadataClient.defaultProbeTimeout;

  @override
  final LlmProviderId providerId;

  final String? _explicitBaseUrl;
  final String? _explicitApiKey;
  final LlmEnvLoader? _envLoader;
  final SecretRedactor _redactor;
  late final LlmHttpTransport _transport;
  late final OllamaMetadataClient _metadataClient;

  /// Keep-alive duration sent to Ollama to prevent premature VRAM KV-cache eviction.
  final String keepAlive;

  /// Timeout waiting for HTTP response headers / connection.
  final Duration requestTimeout;

  /// Shared `/api/show` metadata client backing this driver ([D-1305]).
  OllamaMetadataClient get metadataClient => _metadataClient;

  /// Normalizes an Ollama base URL (e.g. `OLLAMA_HOST=http://192.168.0.5:11434/v1` or `0.0.0.0` / `[::]`)
  /// into the native `/api/chat` endpoint URI ([D-008], OM-07).
  static Uri normalizeChatEndpoint(String rawBaseUrl) {
    return ProviderEndpointRegistry.normalizeOllamaEndpoint(
      rawBaseUrl,
      '/api/chat',
    );
  }

  /// Resolves the target `/api/chat` endpoint URI for this driver.
  Uri resolveEndpoint() {
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
          providerId,
          explicitBaseUrl: _explicitBaseUrl,
          envLoader: _envLoader,
        ) ??
        (providerId == LlmProviderId.ollamaCloud
            ? defaultCloudBaseUrl
            : defaultLocalBaseUrl);
    return normalizeChatEndpoint(raw);
  }

  String? _resolveApiKey() {
    return ProviderEndpointRegistry.resolveApiKey(
      LlmProviderId.ollamaCloud,
      explicitApiKey: _explicitApiKey,
      envLoader: _envLoader,
      redactor: _redactor,
    );
  }

  /// Derives the normalized root URI (without `/api/chat`) used as cache key and `/api/show` base ([D-1005]).
  Uri resolveRootUri() {
    final raw = ProviderEndpointRegistry.resolveRawBaseUrl(
          providerId,
          explicitBaseUrl: _explicitBaseUrl,
          envLoader: _envLoader,
        ) ??
        (providerId == LlmProviderId.ollamaCloud
            ? defaultCloudBaseUrl
            : defaultLocalBaseUrl);
    return ProviderEndpointRegistry.normalizeOllamaRootUri(raw);
  }

  /// Resolves the target `/api/show` endpoint URI for this driver ([D-1005]).
  Uri resolveShowEndpoint() {
    return ProviderEndpointRegistry.appendPath(resolveRootUri(), '/api/show');
  }

  /// Returns a warm, unexpired positive `/api/show` capability for [modelName],
  /// or `null` if uncached, expired, or negatively cached. Never performs HTTP ([D-1004], [D-1005]).
  OllamaThinkingCapability? cachedThinkingCapability(String modelName) {
    return _metadataClient.cachedThinkingCapability(
      resolveRootUri(),
      modelName,
    );
  }

  /// Synchronously returns warm cached [VisionCapability] for [modelName] without HTTP ([D-1712]).
  VisionCapability cachedVisionCapability(String modelName) {
    return _metadataClient.cachedVisionCapability(
      resolveRootUri(),
      modelName,
    );
  }

  /// Resolves [VisionCapability] for [modelName] via [OllamaMetadataClient] ([D-1712]).
  ///
  /// Reuses the 10-minute positive `showPayload` cache (`0` HTTP) and never consults
  /// `thinkingNegativeUntilUtc`.
  Future<VisionCapability> resolveVisionCapability(
    String modelName, {
    CancellationToken? cancelToken,
  }) {
    final effectiveTimeout =
        requestTimeout < showProbeTimeout ? requestTimeout : showProbeTimeout;
    final apiKey =
        providerId == LlmProviderId.ollamaCloud ? _resolveApiKey() : null;
    final headers = (apiKey != null && apiKey.isNotEmpty)
        ? <String, String>{'Authorization': 'Bearer $apiKey'}
        : null;
    return _metadataClient.resolveVisionCapability(
      resolveRootUri(),
      modelName,
      headers: headers,
      timeout: effectiveTimeout,
      cancelToken: cancelToken,
    );
  }

  Future<OllamaThinkingCapability?> _resolveThinkingCapability(
    String modelName, {
    String? apiKey,
    CancellationToken? cancelToken,
  }) {
    final effectiveTimeout =
        requestTimeout < showProbeTimeout ? requestTimeout : showProbeTimeout;
    final headers = (apiKey != null && apiKey.isNotEmpty)
        ? <String, String>{'Authorization': 'Bearer $apiKey'}
        : null;
    return _metadataClient.resolveThinkingCapability(
      resolveRootUri(),
      modelName,
      headers: headers,
      timeout: effectiveTimeout,
      cancelToken: cancelToken,
    );
  }

  /// Builds the native Ollama `/api/chat` JSON payload from a canonical [LlmChatRequest].
  ///
  /// Intentionally never emits per-turn dynamic `options.num_ctx` ([D-209] §4.2) so Ollama
  /// does not reload the model or evict its VRAM KV cache between turns.
  Map<String, dynamic> buildRequestBody(
    LlmChatRequest request, {
    OllamaThinkingCapability? thinkingCapability,
  }) {
    final messages = <Map<String, dynamic>>[];
    for (final msg in request.prompt.messages) {
      switch (msg.role) {
        case ProjectedRole.system:
          messages.add(<String, dynamic>{
            'role': 'system',
            'content': msg.content,
          });
        case ProjectedRole.user:
          if (msg.images.isEmpty) {
            messages.add(<String, dynamic>{
              'role': 'user',
              'content': msg.content,
            });
          } else {
            final encodedImages = <String>[
              for (final img in msg.images)
                base64Encode(request.requireImageBytes(img)),
            ];
            messages.add(<String, dynamic>{
              'role': 'user',
              'content': msg.content,
              'images': encodedImages,
            });
          }
        case ProjectedRole.assistant:
          final entry = <String, dynamic>{
            'role': 'assistant',
            'content': msg.content,
          };
          if (msg.thoughtText != null && msg.thoughtText!.isNotEmpty) {
            entry['thinking'] = msg.thoughtText;
          }
          if (msg.toolCalls.isNotEmpty) {
            entry['tool_calls'] = msg.toolCalls
                .map(
                  (tc) => <String, dynamic>{
                    'id': tc.id,
                    'type': 'function',
                    'function': <String, dynamic>{
                      'name': tc.name,
                      'arguments': tc.arguments,
                    },
                  },
                )
                .toList(growable: false);
          }
          messages.add(entry);
        case ProjectedRole.tool:
          messages.add(<String, dynamic>{
            'role': 'tool',
            'content': msg.content,
            'tool_name': msg.toolName ?? '',
            if (msg.toolCallId != null) 'tool_call_id': msg.toolCallId,
          });
      }
    }

    final options = <String, dynamic>{
      if (request.temperature != null) 'temperature': request.temperature,
      if (request.maxTokens != null) 'num_predict': request.maxTokens,
    };

    final body = <String, dynamic>{
      'model': request.model.modelName,
      'messages': messages,
      if (request.prompt.tools.isNotEmpty)
        'tools': request.prompt.tools
            .map((t) => t.toJson())
            .toList(growable: false),
      'stream': request.stream,
      if (keepAlive.trim().isNotEmpty) 'keep_alive': keepAlive,
      if (options.isNotEmpty) 'options': options,
    };

    if (request.reasoningEffort != null) {
      final effectiveCap = thinkingCapability ??
          cachedThinkingCapability(request.model.modelName);
      final resolution = ReasoningEffortMapper.resolveOllama(
        request.model.modelName,
        request.reasoningEffort,
        capability: effectiveCap,
      );
      if (resolution.action == ReasoningEffortWireAction.sendEffort ||
          resolution.action == ReasoningEffortWireAction.sendBoolean) {
        body['think'] = resolution.wireValue;
      }
    }

    return body;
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
          message:
              'OllamaDriver(${providerId.id}) received model for ${request.model.provider.id}.',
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

    String? apiKey;
    if (providerId == LlmProviderId.ollamaCloud) {
      apiKey = _resolveApiKey();
      if (apiKey == null) {
        throw const LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'MISSING_API_KEY',
            message: 'OLLAMA_API_KEY is not configured for ollama-cloud.',
            recoverable: true,
            hint: 'Set OLLAMA_API_KEY in environment or .agent_os/.env.',
          ),
        );
      }
    }

    OllamaThinkingCapability? resolvedThinkingCap;
    if (request.reasoningEffort != null) {
      resolvedThinkingCap = await _resolveThinkingCapability(
        request.model.modelName,
        apiKey: apiKey,
        cancelToken: cancelToken,
      );
    }

    final endpoint = resolveEndpoint();
    final endpointStr = endpoint.toString();
    final bodyJson = jsonEncode(
      buildRequestBody(
        request,
        thinkingCapability: resolvedThinkingCap,
      ),
    );
    final httpRequest = http.Request('POST', endpoint)
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = 'application/x-ndjson, application/json'
      ..body = bodyJson;

    if (apiKey != null) {
      httpRequest.headers['Authorization'] = 'Bearer $apiKey';
    }

    final stopwatch = Stopwatch()..start();
    final response = await _transport.send(
      httpRequest,
      cancelToken: cancelToken,
      endpointStr: endpointStr,
    );

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final errorBody = await _transport.readErrorBody(response);
      throw _transport.mapHttpError(
        statusCode: response.statusCode,
        errorBody: errorBody,
        endpointStr: endpointStr,
        unauthorizedReason: 'UNAUTHORIZED',
        mapBadRequestAndServerError: false,
        hasImageInput: request.hasImageInput,
        preflightVisionCapability: request.preflightVisionCapability,
      );
    }

    final accumulator = StreamingChatAccumulator(
      stopwatch: stopwatch,
      endpointStr: endpointStr,
    );
    var sawDone = false;

    final lineStream = response.stream
        .transform(const Utf8Decoder(allowMalformed: true))
        .transform(const LineSplitter());

    await for (final rawLine
        in _transport.withStreamCancellation(lineStream, cancelToken)) {
      final line = rawLine.trim();
      if (line.isEmpty) {
        continue;
      }

      final Map<String, dynamic> chunk;
      try {
        final decoded = jsonDecode(line);
        if (decoded is! Map<String, dynamic>) {
          throw const FormatException('Expected JSON object chunk.');
        }
        chunk = decoded;
      } on FormatException catch (e) {
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'INVALID_RESPONSE_FORMAT',
            message: _redactor.redactString(
              'Invalid NDJSON chunk from Ollama: $e',
            ),
            recoverable: true,
          ),
        );
      }

      if (chunk['error'] != null) {
        final errorText = chunk['error'].toString();
        final isVisionErr = request.hasImageInput &&
            LlmHttpTransport.isVisionUnsupportedErrorBody(errorText);
        throw LlmDriverException(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: isVisionErr ? 'VISION_NOT_SUPPORTED' : 'PROVIDER_ERROR',
            message: _redactor.redactString(errorText),
            recoverable: !isVisionErr,
          ),
        );
      }

      final message = chunk['message'];
      if (message is Map<String, dynamic>) {
        final thoughtEv = accumulator.appendThought(
          message['thinking'] as String?,
        );
        if (thoughtEv != null) {
          yield thoughtEv;
        }

        final textEv = accumulator.appendContent(message['content'] as String?);
        if (textEv != null) {
          yield textEv;
        }

        final rawToolCalls = message['tool_calls'];
        if (rawToolCalls is List) {
          for (final item in rawToolCalls) {
            if (item is! Map) {
              continue;
            }
            final tcMap = Map<String, dynamic>.from(item);
            final fnRaw = tcMap['function'];
            final fnMap = fnRaw is Map
                ? Map<String, dynamic>.from(fnRaw)
                : const <String, dynamic>{};
            final name = (fnMap['name'] as String?) ?? '';
            final args = _decodeArguments(fnMap['arguments']);
            final rawId = (tcMap['id'] as String?)?.trim();
            final id = (rawId != null && rawId.isNotEmpty)
                ? rawId
                : 'call_${accumulator.directToolCalls.length + 1}';

            final spec = LlmToolCallSpec(
              id: id,
              name: name,
              arguments: args,
            );
            accumulator.addDirectToolCall(spec);
            yield LlmToolCallEvent(spec);
          }
        }
      }

      if (chunk['done'] == true) {
        sawDone = true;
        accumulator.markFirstToken();
        final cached = chunk['prompt_eval_cached_count'];
        accumulator.recordUsage(
          promptTokens: (chunk['prompt_eval_count'] as num?)?.toInt() ?? 0,
          completionTokens: (chunk['eval_count'] as num?)?.toInt() ?? 0,
          cachedTokens: cached is num ? cached.toInt() : null,
        );
        accumulator.recordFinishReason(chunk['done_reason'] as String?);
      }
    }

    if (!sawDone) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INCOMPLETE_STREAM',
          message: 'Ollama stream from $endpointStr ended before done=true.',
          recoverable: true,
        ),
      );
    }

    final collectedToolCalls = accumulator.directToolCalls;
    final resolvedFinishReason = collectedToolCalls.isNotEmpty
        ? 'tool_calls'
        : (accumulator.finishReason ?? 'stop');

    yield LlmDoneEvent(
      accumulator.buildResponse(
        toolCalls: collectedToolCalls,
        finishReasonOverride: resolvedFinishReason,
        fallbackTtftToDuration: false,
      ),
    );
  }

  /// Releases the internal HTTP client if owned by this driver.
  void close() {
    _transport.close();
  }

  Map<String, dynamic> _decodeArguments(Object? raw) {
    if (raw == null) {
      return const <String, dynamic>{};
    }
    if (raw is Map) {
      return Map<String, dynamic>.from(raw);
    }
    if (raw is String) {
      final trimmed = raw.trim();
      if (trimmed.isEmpty) {
        return const <String, dynamic>{};
      }
      final decoded = jsonDecode(trimmed);
      if (decoded is Map) {
        return Map<String, dynamic>.from(decoded);
      }
    }
    throw const FormatException('Tool arguments must be a JSON object.');
  }
}
