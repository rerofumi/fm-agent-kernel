import 'dart:math' as math;

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

/// Offline (0-HTTP, 0-DNS) availability snapshot for the Ring 1 `decision`
/// service in a concrete `(cwd, agentHomeDir)` scope ([D-3006], [D-3015]).
final class DecisionAvailabilitySnapshot {
  const DecisionAvailabilitySnapshot({
    required this.configured,
    required this.enabled,
    required this.available,
    this.unavailableReason,
    this.sourcePath,
    this.decisionConfig,
    required this.modelsConfig,
    required this.envLoader,
    this.model,
    this.provider,
    this.wireFormat,
    this.effectiveWireFormat,
    this.baseUrlOrigin,
    this.apiKeyEnv,
    required this.hasApiKey,
    this.maxQuestionsPerCall,
    this.queueBucketId,
  });

  final bool configured;
  final bool enabled;
  final bool available;
  final String? unavailableReason;
  final String? sourcePath;
  final DecisionModelConfig? decisionConfig;
  final ModelsConfig modelsConfig;
  final LlmEnvLoader envLoader;
  final ModelIdentifier? model;
  final LlmProviderId? provider;
  final DecisionWireFormat? wireFormat;
  final String? effectiveWireFormat;
  final String? baseUrlOrigin;
  final String? apiKeyEnv;
  final bool hasApiKey;
  final int? maxQuestionsPerCall;
  final String? queueBucketId;
}

/// Strictly offline (0 HTTP, 0 DNS, 0 file writes) availability resolver for
/// `DecisionSystemService` ([D-3006] §1.2).
final class DecisionAvailabilityResolver {
  const DecisionAvailabilityResolver._();

  /// Inspects `.agent_os/models.json` and local environment credentials for
  /// `(cwd, agentHomeDir)` with strictly 0 network calls.
  static DecisionAvailabilitySnapshot inspectOffline({
    required String cwd,
    String? agentHomeDir,
    ModelsConfig? preloadedConfig,
    String? preloadedSourcePath,
    LlmEnvLoader? preloadedEnvLoader,
    Map<String, String>? processEnvironment,
    Map<String, String> providerBaseUrls = const <String, String>{},
    SessionRunPhase? runPhase,
  }) {
    final ModelsConfig modelsConfig;
    final String? sourcePath;
    if (preloadedConfig != null) {
      modelsConfig = preloadedConfig;
      sourcePath = preloadedSourcePath;
    } else {
      final loaded = ModelsConfigLoader(
        sessionCwd: cwd,
        agentHomeDir: agentHomeDir,
      ).load();
      modelsConfig = loaded.config;
      sourcePath = loaded.sourcePath;
    }

    final envLoader = preloadedEnvLoader ??
        LlmEnvLoader(
          sessionCwd: cwd,
          agentHomeDir: agentHomeDir,
          processEnvironment: processEnvironment,
        );

    final decision = modelsConfig.decision;
    if (decision == null) {
      return DecisionAvailabilitySnapshot(
        configured: false,
        enabled: false,
        available: false,
        unavailableReason: 'NOT_CONFIGURED',
        sourcePath: sourcePath,
        modelsConfig: modelsConfig,
        envLoader: envLoader,
        hasApiKey: false,
      );
    }

    final model = decision.model;
    final provider = model.provider;
    final effectiveWire = _effectiveWireFormatName(provider, decision);
    final providerMax = DecisionRouter.defaultMaxQuestionsFor(
      provider,
      wireFormat: decision.effectiveOpenAiCompatWireFormat,
    );
    final configuredMax = decision.maxQuestionsPerCall;
    final effectiveMaxQuestions = providerMax <= 0
        ? null
        : (configuredMax != null && configuredMax > 0)
            ? math.min(providerMax, configuredMax)
            : providerMax;

    final isDynamicProvider =
        !provider.isBuiltin && modelsConfig.hasProvider(provider);
    final apiKeyEnvOverride = decision.apiKeyEnv ??
        (isDynamicProvider ? modelsConfig.forProvider(provider).apiKeyEnv : null);
    final resolvedApiKey = ProviderEndpointRegistry.resolveApiKey(
      provider,
      envLoader: envLoader,
      processEnvironment: processEnvironment,
      overrideEnvVars: apiKeyEnvOverride != null
          ? <String>[apiKeyEnvOverride]
          : (!provider.isBuiltin ? const <String>[] : null),
    );
    final hasApiKey = resolvedApiKey != null && resolvedApiKey.isNotEmpty;

    final customDecisionBase = _nonEmpty(decision.baseUrl);
    final customOverrideBase = _nonEmpty(providerBaseUrls[provider.id]);
    final customProviderBase =
        _nonEmpty(modelsConfig.forProvider(provider).baseUrl);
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

    String? baseUrlOrigin;
    String? baseUrlErrorReason;
    if (rawBaseUrl == null || rawBaseUrl.trim().isEmpty) {
      baseUrlErrorReason = 'MISSING_BASE_URL';
    } else {
      final urlValidation = _validateStaticBaseUrl(
        provider: provider,
        rawBaseUrl: rawBaseUrl,
        isCustomBaseUrl: isCustomBaseUrl,
      );
      if (!urlValidation.ok || urlValidation.value == null) {
        baseUrlErrorReason = urlValidation.error?.reason ?? 'INVALID_BASE_URL';
      } else {
        baseUrlOrigin = ProviderEndpointRegistry.normalizeOriginKey(
          urlValidation.value!,
        );
      }
    }

    final isUnsupportedDecisionProvider =
        provider == LlmProviderId.nousPortal ||
            provider == LlmProviderId.opencodeGo;
    final queueBucketId = isUnsupportedDecisionProvider
        ? null
        : ProviderExecutionQueue.resolveDecisionQueueBucket(
            decision: decision,
            modelsConfig: modelsConfig,
            envLoader: envLoader,
            processEnvironment: processEnvironment,
            providerBaseUrls: providerBaseUrls,
          ).bucketId;

    String? unavailableReason;
    if (runPhase != null && runPhase != SessionRunPhase.task) {
      unavailableReason = 'PHASE_NOT_ALLOWED';
    } else if (!decision.enable) {
      unavailableReason = 'DISABLED';
    } else if (isUnsupportedDecisionProvider) {
      unavailableReason = 'UNSUPPORTED_DECISION_PROVIDER';
    } else if (!modelsConfig.forProvider(provider).enable) {
      unavailableReason = 'PROVIDER_DISABLED';
    } else {
      final requiresApiKey = apiKeyEnvOverride != null ||
          ProviderEndpointRegistry.specFor(provider).requiresApiKey;
      if (requiresApiKey && !hasApiKey) {
        unavailableReason = 'MISSING_API_KEY';
      } else if (baseUrlErrorReason != null) {
        unavailableReason = baseUrlErrorReason;
      }
    }

    return DecisionAvailabilitySnapshot(
      configured: true,
      enabled: decision.enable,
      available: unavailableReason == null,
      unavailableReason: unavailableReason,
      sourcePath: sourcePath,
      decisionConfig: decision,
      modelsConfig: modelsConfig,
      envLoader: envLoader,
      model: model,
      provider: provider,
      wireFormat: decision.wireFormat,
      effectiveWireFormat: effectiveWire,
      baseUrlOrigin: baseUrlOrigin,
      apiKeyEnv: apiKeyEnvOverride,
      hasApiKey: hasApiKey,
      maxQuestionsPerCall: effectiveMaxQuestions,
      queueBucketId: queueBucketId,
    );
  }

  static String? _effectiveWireFormatName(
    LlmProviderId provider,
    DecisionModelConfig decision,
  ) {
    return switch (provider) {
      LlmProviderId.localOllama ||
      LlmProviderId.ollamaCloud ||
      LlmProviderId.gemini ||
      LlmProviderId.openRouter =>
        'systemone',
      LlmProviderId.openai => 'openai_decisions',
      LlmProviderId.nousPortal || LlmProviderId.opencodeGo => null,
      _ => decision.effectiveOpenAiCompatWireFormat.wireValue,
    };
  }

  static SyscallResult<Uri> _validateStaticBaseUrl({
    required LlmProviderId provider,
    required String rawBaseUrl,
    required bool isCustomBaseUrl,
  }) {
    if (isCustomBaseUrl) {
      // Custom baseUrl MUST be validated BEFORE any 0.0.0.0 / [::] rewrite ([D-3005], [D-3006]).
      return DecisionBaseUrlValidator.validateStaticSyntaxAndLiteralIp(
        rawBaseUrl,
      );
    }
    if (provider == LlmProviderId.localOllama) {
      try {
        final normalizedRoot =
            ProviderEndpointRegistry.normalizeOllamaRootUri(rawBaseUrl);
        return DecisionBaseUrlValidator.validateStaticSyntaxAndLiteralIp(
          normalizedRoot.toString(),
        );
      } catch (e) {
        return SyscallResult<Uri>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_BASE_URL',
            message: 'Invalid Ollama base URL: $e',
            recoverable: false,
          ),
        );
      }
    }
    if (provider == LlmProviderId.openaiCompat &&
        !rawBaseUrl.trim().contains('://')) {
      try {
        final normalized =
            ProviderEndpointRegistry.normalizeOpenAiCompatDecisionsUri(
          rawBaseUrl,
          normalizeLoopback: true,
        );
        return DecisionBaseUrlValidator.validateStaticSyntaxAndLiteralIp(
          normalized.toString(),
        );
      } catch (e) {
        return SyscallResult<Uri>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_BASE_URL',
            message: 'Invalid openai-compat base URL: $e',
            recoverable: false,
          ),
        );
      }
    }
    return DecisionBaseUrlValidator.validateStaticSyntaxAndLiteralIp(
      rawBaseUrl,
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
