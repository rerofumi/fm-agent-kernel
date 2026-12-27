import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:agent_kernel/agent_kernel.dart';
import 'package:http/http.dart' as http;

import '../llm/llm_env_loader.dart';
import '../llm/llm_http_transport.dart';
import '../llm/model_family_catalog.dart';
import '../llm/models_config.dart';
import '../llm/ollama_metadata_client.dart';
import '../llm/provider_endpoint_registry.dart';
import '../llm/provider_execution_queue.dart';
import '../net/ssrf_guard.dart';
import 'decision_base_url_validator.dart';
import 'decision_models.dart';
import 'openai_decisions_codec.dart';
import 'system_one_decision_codec.dart';

/// Multi-provider Decisions / System One driver contract ([D-3004]).
abstract interface class DecisionDriver {
  Future<DecisionExecutionResult> evaluate(DecisionRequest request);
  void close();
}

/// Default multi-provider Decisions router implementing:
/// - 6 supported providers (`local-ollama`, `ollama-cloud`, `gemini`, `openai`,
///   `openrouter`, `openai-compat` with `systemone` / `openai_decisions` dialects)
/// - 0-HTTP Fail-Fast rejection for `nous-portal`
/// - Pre-normalization SSRF validation (`0.0.0.0` / `[::]` / metadata / DNS rebinding)
///   and `followRedirects = false`
/// - `SecretRedactor` registration prior to HTTP construction
/// - Vision preflight (`OllamaMetadataClient` 10-minute cache & `ModelFamilyCatalog`)
/// - Deterministic question chunking with per-chunk `ProviderExecutionQueue` lease
///   arbitration and Fail-Closed usage preservation ([D-3004], [D-3005]).
class DecisionRouter implements DecisionDriver {
  DecisionRouter({
    this.modelsConfig,
    this.envLoader,
    this.processEnvironment,
    Map<String, String> providerBaseUrls = const <String, String>{},
    http.Client? httpClient,
    SecretRedactor? redactor,
    this.executionQueue,
    OllamaMetadataClient? ollamaMetadataClient,
    DecisionBaseUrlValidator? baseUrlValidator,
    DnsLookupCallback? dnsLookup,
    this.requestTimeout = const Duration(seconds: 60),
  })  : providerBaseUrls = Map<String, String>.unmodifiable(<String, String>{
          for (final entry in providerBaseUrls.entries)
            if (entry.key.trim().isNotEmpty && entry.value.trim().isNotEmpty)
              entry.key.trim(): entry.value.trim(),
        }),
        _httpClient = httpClient ?? http.Client(),
        _ownsHttpClient = httpClient == null,
        redactor = redactor ?? SecretRedactor(),
        _ollamaMetadataClient = ollamaMetadataClient,
        _baseUrlValidator = baseUrlValidator ??
            DecisionBaseUrlValidator(dnsLookup: dnsLookup);

  static const int ollamaCloudMaxImages = 4;
  static const int ollamaCloudMaxImageBytes = 4 * 1024 * 1024; // 4 MiB

  static const String _fallbackToolHint =
      'Decision model evaluation is unavailable. Fall back to standard read-only tools (sys_grep, sys_glob, sys_read_lines, sys_jj_diff) to continue your task.';

  final ModelsConfig? modelsConfig;
  final LlmEnvLoader? envLoader;
  final Map<String, String>? processEnvironment;
  final Map<String, String> providerBaseUrls;
  final http.Client _httpClient;
  final bool _ownsHttpClient;
  final SecretRedactor redactor;
  final ProviderExecutionQueue? executionQueue;
  final OllamaMetadataClient? _ollamaMetadataClient;
  final DecisionBaseUrlValidator _baseUrlValidator;
  final Duration requestTimeout;
  bool _closed = false;

  /// Returns the provider's default maximum questions per single HTTP request ([D-3004], [D-3206]).
  static int defaultMaxQuestionsFor(
    LlmProviderId provider, {
    DecisionWireFormat wireFormat = DecisionWireFormat.auto,
  }) {
    return switch (provider) {
      LlmProviderId.localOllama => 64,
      LlmProviderId.ollamaCloud => 64,
      LlmProviderId.openRouter => 64,
      LlmProviderId.openai => 400,
      LlmProviderId.gemini => 1000,
      LlmProviderId.nousPortal || LlmProviderId.opencodeGo => 0,
      _ => wireFormat == DecisionWireFormat.openaiDecisions ? 400 : 64,
    };
  }

  @override
  Future<DecisionExecutionResult> evaluate(DecisionRequest request) async {
    final provider = request.model.provider;

    // 1. Fail-Fast with 0 HTTP for unsupported `nous-portal` / `opencode-go` ([D-3004]).
    if (provider == LlmProviderId.nousPortal ||
        provider == LlmProviderId.opencodeGo) {
      return DecisionExecutionResult.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'UNSUPPORTED_DECISION_PROVIDER',
          message:
              'Provider "${provider.id}" does not provide a Decisions / System One API endpoint.',
          recoverable: false,
          hint:
              'Configure a supported Decisions provider (local-ollama, ollama-cloud, gemini, openai, openrouter, or openai-compat) in .agent_os/models.json, or fall back to standard read-only tools.',
        ),
      );
    }

    // 2. Validate Canonical IR questions & still-image constraints before any network I/O.
    final validationError = _validateRequest(request);
    if (validationError != null) {
      return DecisionExecutionResult.failure(validationError);
    }

    final effectiveDecisionCfg =
        request.decisionConfig ?? modelsConfig?.decision;
    final isOpenAiCompatFamily =
        provider == LlmProviderId.openaiCompat || !provider.isBuiltin;
    final effectiveWireFormat = isOpenAiCompatFamily
        ? (effectiveDecisionCfg?.effectiveOpenAiCompatWireFormat ??
            DecisionWireFormat.systemone)
        : DecisionWireFormat.auto;
    final useOpenAiArrayDialect = provider == LlmProviderId.openai ||
        (isOpenAiCompatFamily &&
            effectiveWireFormat == DecisionWireFormat.openaiDecisions);

    // 3. Resolve API key and register with SecretRedactor BEFORE building requests ([D-3005], [D-3206]).
    final apiKeyEnvOverride = effectiveDecisionCfg?.apiKeyEnv ??
        (!provider.isBuiltin
            ? modelsConfig?.forProvider(provider).apiKeyEnv
            : null);
    final apiKey = ProviderEndpointRegistry.resolveApiKey(
      provider,
      envLoader: envLoader,
      redactor: redactor,
      processEnvironment: processEnvironment,
      overrideEnvVars: apiKeyEnvOverride != null
          ? <String>[apiKeyEnvOverride]
          : (!provider.isBuiltin ? const <String>[] : null),
    );
    final requiresKey =
        ProviderEndpointRegistry.specFor(provider).requiresApiKey ||
            apiKeyEnvOverride != null;
    if (requiresKey && apiKey == null) {
      final envHint = apiKeyEnvOverride ??
          ProviderEndpointRegistry.apiKeyEnvVars(provider).join(' / ');
      return DecisionExecutionResult.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_API_KEY',
          message:
              'Required API key for Decision provider "${provider.id}" is not configured (expected env: $envHint).',
          recoverable: false,
          hint: _fallbackToolHint,
        ),
      );
    }

    // 4. Resolve base URL & enforce SSRF validation BEFORE loopback rewrite for custom baseUrl ([D-3005], [D-3206]).
    final customDecisionBase = _nonEmpty(effectiveDecisionCfg?.baseUrl);
    final customOverrideBase = _nonEmpty(providerBaseUrls[provider.id]);
    final customProviderBase =
        _nonEmpty(modelsConfig?.forProvider(provider).baseUrl);
    final customBaseUrl =
        customDecisionBase ?? customOverrideBase ?? customProviderBase;
    final isCustomBaseUrl = customBaseUrl != null;

    final rawBaseUrl = isCustomBaseUrl
        ? customBaseUrl
        : (provider.isBuiltin
            ? ProviderEndpointRegistry.resolveRawBaseUrl(
                provider,
                envLoader: envLoader,
                processEnvironment: processEnvironment,
              )
            : null);
    if (rawBaseUrl == null || rawBaseUrl.trim().isEmpty) {
      return DecisionExecutionResult.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_BASE_URL',
          message:
              'Base URL is not configured for Decision provider "${provider.id}".',
          recoverable: false,
          hint: _fallbackToolHint,
        ),
      );
    }

    if (isCustomBaseUrl) {
      // Custom baseUrl MUST be validated BEFORE any 0.0.0.0 / [::] -> 127.0.0.1 rewrite.
      final preCheck = await _baseUrlValidator.validate(rawBaseUrl);
      if (!preCheck.ok) {
        return DecisionExecutionResult.failure(preCheck.error!);
      }
    } else if (provider == LlmProviderId.localOllama) {
      // Env-derived OLLAMA_HOST (e.g. 0.0.0.0:11434) is normalized to 127.0.0.1 first,
      // then validated (other 0.0.0.0/8 addresses like 0.0.0.1 remain blocked).
      final normalizedRoot =
          ProviderEndpointRegistry.normalizeOllamaRootUri(rawBaseUrl);
      final envCheck =
          await _baseUrlValidator.validate(normalizedRoot.toString());
      if (!envCheck.ok) {
        return DecisionExecutionResult.failure(envCheck.error!);
      }
    }

    final Uri endpointUri;
    try {
      endpointUri = _resolveEndpointUri(
        provider: provider,
        rawBaseUrl: rawBaseUrl,
        useOpenAiArrayDialect: useOpenAiArrayDialect,
        normalizeLoopbackForCompat: !isCustomBaseUrl,
      );
    } on LlmDriverException catch (e) {
      return DecisionExecutionResult.failure(e.error);
    } catch (e) {
      return DecisionExecutionResult.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BASE_URL',
          message: redactor.redactString(
            'Invalid Decision endpoint URL for "${provider.id}": $e',
          ),
          recoverable: false,
        ),
      );
    }

    // Re-validate final normalized URI for non-custom URLs (e.g. env-derived OPENAI_COMPAT_BASE_URL).
    if (!isCustomBaseUrl && provider != LlmProviderId.localOllama) {
      final endpointCheck =
          await _baseUrlValidator.validate(endpointUri.toString());
      if (!endpointCheck.ok) {
        return DecisionExecutionResult.failure(endpointCheck.error!);
      }
    }

    final authHeaders = _buildAuthHeaders(provider: provider, apiKey: apiKey);

    // 5. Vision preflight & Ollama `/api/show` capability check ([D-3004]).
    final preflightRes = await _runCapabilityPreflight(
      provider: provider,
      modelName: request.model.modelName,
      rawBaseUrl: rawBaseUrl,
      authHeaders: authHeaders,
      hasImages: request.images.isNotEmpty,
      cancelToken: request.cancelToken,
    );
    if (!preflightRes.ok || preflightRes.value == null) {
      return DecisionExecutionResult.failure(preflightRes.error!);
    }
    final preflightVisionCapability = preflightRes.value!;

    // 6. Resolve queue bucket & deterministic chunking ([D-3005]).
    final providerMax = defaultMaxQuestionsFor(
      provider,
      wireFormat: effectiveWireFormat,
    );
    final configuredMax = effectiveDecisionCfg?.maxQuestionsPerCall;
    final chunkSize = (configuredMax != null && configuredMax > 0)
        ? math.min(providerMax, configuredMax)
        : providerMax;

    final decisionCfgForBucket = effectiveDecisionCfg ??
        DecisionModelConfig(
          model: request.model,
          baseUrl: customDecisionBase,
        );
    final bucketSpec = ProviderExecutionQueue.resolveDecisionQueueBucket(
      decision: decisionCfgForBucket,
      modelsConfig: modelsConfig,
      envLoader: envLoader,
      processEnvironment: processEnvironment,
      providerBaseUrls: providerBaseUrls,
    );
    if (executionQueue != null && bucketSpec.isDedicated) {
      executionQueue!.configureBucket(
        bucketSpec.bucketId,
        bucketSpec.maxConcurrent,
      );
    }

    final transport = LlmHttpTransport(
      providerDisplayName: ProviderEndpointRegistry.specFor(provider).displayName,
      httpClient: _httpClient,
      redactor: redactor,
      requestTimeout: request.timeout ?? requestTimeout,
    );

    var accumulatedUsage = DecisionUsage.zero;
    var httpRequests = 0;
    final mergedAnswers = <String, DecisionAnswer>{};

    for (var offset = 0; offset < request.questions.length; offset += chunkSize) {
      if (request.cancelToken?.isCancelled ?? false) {
        return DecisionExecutionResult.failure(
          const SyscallError(
            code: SyscallErrorCode.ecancelled,
            reason: 'CANCELLED',
            message: 'Decision evaluation cancelled before chunk dispatch.',
            recoverable: true,
          ),
          accumulatedUsage: accumulatedUsage,
          httpRequests: httpRequests,
        );
      }

      final quotaErr = request.beforeChunkQuotaCheck?.call(accumulatedUsage);
      if (quotaErr != null) {
        return DecisionExecutionResult.failure(
          quotaErr,
          accumulatedUsage: accumulatedUsage,
          httpRequests: httpRequests,
        );
      }

      final chunkQuestions = request.questions.sublist(
        offset,
        math.min(offset + chunkSize, request.questions.length),
      );

      ProviderQueueLease? lease;
      if (executionQueue != null) {
        try {
          lease = await executionQueue!.acquire(
            providerId: bucketSpec.bucketId,
            priority: request.priority,
            cancelToken: request.cancelToken,
          );
        } on LlmDriverException catch (e) {
          return DecisionExecutionResult.failure(
            e.error,
            accumulatedUsage: accumulatedUsage,
            httpRequests: httpRequests,
          );
        }
      }

      try {
        final chunkResult = await _sendSingleChunkHttp(
          transport: transport,
          provider: provider,
          endpointUri: endpointUri,
          authHeaders: authHeaders,
          request: request,
          chunkQuestions: chunkQuestions,
          useOpenAiArrayDialect: useOpenAiArrayDialect,
          preflightVisionCapability: preflightVisionCapability,
        );
        httpRequests++;
        if (!chunkResult.ok || chunkResult.value == null) {
          // Fail-Closed: never return partial answers on chunk failure; preserve accumulatedUsage.
          return DecisionExecutionResult.failure(
            chunkResult.error!,
            accumulatedUsage: accumulatedUsage,
            httpRequests: httpRequests,
          );
        }
        accumulatedUsage = accumulatedUsage + chunkResult.value!.usage;
        mergedAnswers.addAll(chunkResult.value!.answers);
      } finally {
        lease?.release();
      }
    }

    return DecisionExecutionResult.success(
      DecisionResponse(
        model: request.model,
        answers: mergedAnswers,
        usage: accumulatedUsage,
        httpRequests: httpRequests,
      ),
    );
  }

  @override
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    if (_ownsHttpClient) {
      _httpClient.close();
    }
  }

  SyscallError? _validateRequest(DecisionRequest request) {
    if (request.questions.isEmpty) {
      return const SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'EMPTY_QUESTIONS',
        message: 'Decision request must contain at least one question.',
        recoverable: false,
      );
    }

    final seenIds = <String>{};
    for (final q in request.questions) {
      if (!kDecisionQuestionIdPattern.hasMatch(q.id)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_QUESTION_ID',
          message:
              'Decision question id "${q.id}" must match ^[A-Za-z0-9_.:-]{1,64}\$.',
          recoverable: false,
        );
      }
      if (!seenIds.add(q.id)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'DUPLICATE_QUESTION_ID',
          message: 'Duplicate Decision question id "${q.id}".',
          recoverable: false,
        );
      }
      if (q.instructions.trim().isEmpty) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_QUESTION_INSTRUCTIONS',
          message: 'Decision question "${q.id}" must have non-empty instructions.',
          recoverable: false,
        );
      }
      switch (q) {
        case DecisionPredicateQuestion():
          break;
        case DecisionChoiceQuestion():
          if (q.options.length < 2 || q.options.length > 255) {
            return SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_CHOICE_OPTIONS',
              message:
                  'Choice question "${q.id}" must define between 2 and 255 options.',
              recoverable: false,
            );
          }
          for (final key in q.options.keys) {
            if (key.trim().isEmpty || key.length > 64) {
              return SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_CHOICE_OPTION_KEY',
                message:
                    'Choice question "${q.id}" contains an empty or >64-char option key.',
                recoverable: false,
              );
            }
          }
        case DecisionScoreQuestion():
          if (q.levels.length < 2 || q.levels.length > 255) {
            return SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_SCORE_LEVELS',
              message:
                  'Score question "${q.id}" must define between 2 and 255 levels.',
              recoverable: false,
            );
          }
          for (final level in q.levels) {
            if (level.label.trim().isEmpty) {
              return SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_SCORE_LEVEL_LABEL',
                message:
                    'Score question "${q.id}" contains an empty level label.',
                recoverable: false,
              );
            }
          }
      }
    }

    for (final img in request.images) {
      if (!ImageAttachmentRef.allowedMimeTypes.contains(img.mimeType)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_IMAGE_FORMAT',
          message:
              'Unsupported image MIME type "${img.mimeType}" for "${img.sourceLabel}". Only image/png, image/jpeg, and image/webp are supported.',
          recoverable: false,
        );
      }
    }

    if (request.model.provider == LlmProviderId.ollamaCloud &&
        request.images.isNotEmpty) {
      if (request.images.length > ollamaCloudMaxImages) {
        return const SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IMAGE_SIZE_EXCEEDED',
          message:
              'ollama-cloud Decisions accepts at most $ollamaCloudMaxImages images per request.',
          recoverable: false,
        );
      }
      for (final img in request.images) {
        if (img.bytes.length > ollamaCloudMaxImageBytes) {
          return SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'IMAGE_SIZE_EXCEEDED',
            message:
                'Image "${img.sourceLabel}" (${img.bytes.length} bytes) exceeds ollama-cloud 4 MiB per-image limit.',
            recoverable: false,
          );
        }
      }
    }

    return null;
  }

  Uri _resolveEndpointUri({
    required LlmProviderId provider,
    required String rawBaseUrl,
    required bool useOpenAiArrayDialect,
    required bool normalizeLoopbackForCompat,
  }) {
    return switch (provider) {
      LlmProviderId.localOllama || LlmProviderId.ollamaCloud =>
        ProviderEndpointRegistry.normalizeOllamaDecisionsUri(rawBaseUrl),
      LlmProviderId.gemini =>
        ProviderEndpointRegistry.normalizeGeminiDecisionsUri(rawBaseUrl),
      LlmProviderId.openai =>
        ProviderEndpointRegistry.normalizeOpenAiDecisionsUri(rawBaseUrl),
      LlmProviderId.openRouter =>
        ProviderEndpointRegistry.normalizeOpenRouterDecisionsUri(rawBaseUrl),
      LlmProviderId.nousPortal || LlmProviderId.opencodeGo =>
        throw StateError('Unreachable ${provider.id}'),
      _ =>
        ProviderEndpointRegistry.normalizeOpenAiCompatDecisionsUri(
          rawBaseUrl,
          openAiDecisionsDialect: useOpenAiArrayDialect,
          normalizeLoopback: normalizeLoopbackForCompat,
        ),
    };
  }

  Map<String, String> _buildAuthHeaders({
    required LlmProviderId provider,
    required String? apiKey,
  }) {
    if (apiKey == null || apiKey.isEmpty) {
      return const <String, String>{};
    }
    if (provider == LlmProviderId.gemini) {
      return <String, String>{'x-goog-api-key': apiKey};
    }
    if (provider == LlmProviderId.localOllama) {
      return const <String, String>{};
    }
    return <String, String>{'Authorization': 'Bearer $apiKey'};
  }

  Future<SyscallResult<VisionCapability>> _runCapabilityPreflight({
    required LlmProviderId provider,
    required String modelName,
    required String rawBaseUrl,
    required Map<String, String> authHeaders,
    required bool hasImages,
    CancellationToken? cancelToken,
  }) async {
    if (provider == LlmProviderId.localOllama ||
        provider == LlmProviderId.ollamaCloud) {
      final metadataClient = _ollamaMetadataClient;
      if (metadataClient != null) {
        final rootUri =
            ProviderEndpointRegistry.normalizeOllamaRootUri(rawBaseUrl);
        var visionCap = metadataClient.cachedVisionCapability(
          rootUri,
          modelName,
        );
        if (hasImages) {
          try {
            visionCap = await metadataClient.resolveVisionCapability(
              rootUri,
              modelName,
              headers: authHeaders,
              cancelToken: cancelToken,
            );
          } on LlmDriverException catch (e) {
            return SyscallResult<VisionCapability>.failure(e.error);
          }
          if (visionCap == VisionCapability.unsupported) {
            return SyscallResult<VisionCapability>.failure(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'VISION_NOT_SUPPORTED',
                message:
                    'Ollama model "$modelName" does not support image (vision) input.',
                recoverable: false,
                hint: _fallbackToolHint,
              ),
            );
          }
        }

        // If the 10-minute positive `/api/show` cache is warm, inspect `capabilities`
        // with 0 extra HTTP calls to reject non-decision models before `/v1/systemone`.
        if (metadataClient.cachedVisionCapability(rootUri, modelName) !=
            VisionCapability.unknown) {
          final showPayload = await metadataClient.fetchShowForContextWindow(
            rootUri,
            modelName,
            headers: authHeaders,
            cancelToken: cancelToken,
          );
          final caps = showPayload?['capabilities'];
          if (caps is List && !caps.contains('decision')) {
            return SyscallResult<VisionCapability>.failure(
              SyscallError(
                code: SyscallErrorCode.eprovider,
                reason: 'MODEL_NOT_DECISION_CAPABLE',
                message:
                    'Ollama model "$modelName" does not declare "decision" capability in /api/show.',
                recoverable: false,
                hint: _fallbackToolHint,
              ),
            );
          }
        }

        return SyscallResult<VisionCapability>.success(visionCap);
      }
      return const SyscallResult<VisionCapability>.success(
        VisionCapability.unknown,
      );
    }

    if (provider == LlmProviderId.openai || provider == LlmProviderId.gemini) {
      final staticVision = ModelFamilyCatalog.lookupStaticVisionCapability(
        provider,
        modelName,
      );
      if (hasImages && staticVision == false) {
        return SyscallResult<VisionCapability>.failure(
          SyscallError(
            code: SyscallErrorCode.eprovider,
            reason: 'VISION_NOT_SUPPORTED',
            message:
                'Model "${provider.id}/$modelName" does not support image (vision) input.',
            recoverable: false,
            hint: _fallbackToolHint,
          ),
        );
      }
      return SyscallResult<VisionCapability>.success(
        staticVision == true
            ? VisionCapability.supported
            : VisionCapability.unknown,
      );
    }

    return const SyscallResult<VisionCapability>.success(
      VisionCapability.unknown,
    );
  }

  Future<SyscallResult<DecodedDecisionChunk>> _sendSingleChunkHttp({
    required LlmHttpTransport transport,
    required LlmProviderId provider,
    required Uri endpointUri,
    required Map<String, String> authHeaders,
    required DecisionRequest request,
    required List<DecisionQuestion> chunkQuestions,
    required bool useOpenAiArrayDialect,
    required VisionCapability preflightVisionCapability,
  }) async {
    final payload = useOpenAiArrayDialect
        ? OpenAiDecisionsCodec.encodeRequest(
            model: request.model,
            stateText: request.stateText,
            stateJson: request.stateJson,
            images: request.images,
            questions: chunkQuestions,
          )
        : SystemOneDecisionCodec.encodeRequest(
            provider: provider,
            model: request.model,
            stateText: request.stateText,
            stateJson: request.stateJson,
            images: request.images,
            questions: chunkQuestions,
          );

    final httpReq = http.Request('POST', endpointUri)
      ..followRedirects = false
      ..headers['Content-Type'] = 'application/json'
      ..headers['Accept'] = 'application/json'
      ..headers.addAll(authHeaders)
      ..body = jsonEncode(payload);

    final http.StreamedResponse response;
    try {
      response = await transport.send(
        httpReq,
        cancelToken: request.cancelToken,
        timeout: request.timeout ?? requestTimeout,
        endpointStr: endpointUri.toString(),
      );
    } on LlmDriverException catch (e) {
      return SyscallResult<DecodedDecisionChunk>.failure(e.error);
    }

    // Block all HTTP 3xx redirects to prevent metadata SSRF redirection ([D-3005]).
    if (response.statusCode >= 300 && response.statusCode < 400) {
      await transport.drainQuietly(response);
      return SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.eacces,
          reason: 'SSRF_REDIRECT_BLOCKED',
          message:
              'Decision endpoint returned HTTP ${response.statusCode} redirect; redirects are forbidden by Decision SSRF policy.',
          recoverable: false,
          details: <String, dynamic>{'statusCode': response.statusCode},
        ),
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      final errBody = await transport.readErrorBody(response);
      final mapped = transport.mapHttpError(
        statusCode: response.statusCode,
        errorBody: errBody,
        endpointStr: endpointUri.toString(),
        hasImageInput: request.images.isNotEmpty,
        preflightVisionCapability: preflightVisionCapability,
      );
      if (response.statusCode == 404 &&
          mapped.error.reason == 'PROVIDER_BAD_REQUEST') {
        final lower = errBody.toLowerCase();
        if (lower.contains('not found') || lower.contains('pull')) {
          return SyscallResult<DecodedDecisionChunk>.failure(
            SyscallError(
              code: SyscallErrorCode.eprovider,
              reason: 'MODEL_NOT_FOUND',
              message: mapped.error.message,
              recoverable: true,
              hint: _fallbackToolHint,
              details: mapped.error.details,
            ),
          );
        }
      }
      return SyscallResult<DecodedDecisionChunk>.failure(mapped.error);
    }

    final String rawBody;
    try {
      rawBody = await response.stream
          .transform(const Utf8Decoder(allowMalformed: true))
          .join()
          .timeout(request.timeout ?? requestTimeout);
    } on TimeoutException {
      return SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.etimedout,
          reason: 'PROVIDER_TIMEOUT',
          message: 'Timed out reading Decision response body from $endpointUri.',
          recoverable: true,
        ),
      );
    } catch (e) {
      return SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'STREAM_READ_ERROR',
          message: redactor.redactString(
            'Failed reading Decision response body: $e',
          ),
          recoverable: true,
        ),
      );
    }

    final Object? decoded;
    try {
      decoded = jsonDecode(rawBody);
    } catch (e) {
      return SyscallResult<DecodedDecisionChunk>.failure(
        SyscallError(
          code: SyscallErrorCode.eprovider,
          reason: 'INVALID_DECISION_RESPONSE',
          message: redactor.redactString(
            'Decision endpoint returned invalid JSON: $e',
          ),
          recoverable: false,
        ),
      );
    }

    return useOpenAiArrayDialect
        ? OpenAiDecisionsCodec.decodeResponse(
            decodedJson: decoded,
            questions: chunkQuestions,
          )
        : SystemOneDecisionCodec.decodeResponse(
            decodedJson: decoded,
            questions: chunkQuestions,
          );
  }

  static String? _nonEmpty(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
