import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';

import 'llm_env_loader.dart';
import 'llm_provider_strategy.dart';

/// Static endpoint and credential metadata for a supported LLM provider ([D-1304]).
final class ProviderEndpointSpec {
  const ProviderEndpointSpec({
    required this.providerId,
    required this.displayName,
    required this.defaultBaseUrl,
    required this.baseUrlEnvVar,
    required this.apiKeyEnvVars,
    required this.requiresApiKey,
  });

  final LlmProviderId providerId;
  final String displayName;
  final String? defaultBaseUrl;
  final String baseUrlEnvVar;
  final List<String> apiKeyEnvVars;
  final bool requiresApiKey;

  /// Primary environment variable name for this provider's API key, if any.
  String? get primaryApiKeyEnvVar =>
      apiKeyEnvVars.isEmpty ? null : apiKeyEnvVars.first;

  /// Creates a fallback endpoint specification for a dynamic `openai-compat` provider ([D-3205]).
  factory ProviderEndpointSpec.dynamicOpenAiCompat(LlmProviderId providerId) {
    return ProviderEndpointSpec(
      providerId: providerId,
      displayName: 'OpenAI-Compatible (${providerId.id})',
      defaultBaseUrl: null,
      baseUrlEnvVar: '',
      apiKeyEnvVars: const <String>[],
      requiresApiKey: false,
    );
  }
}

/// Centralized registry for all 7 LLM providers' default base URLs, environment
/// variable names, API key resolution, and URL normalization ([D-1304]).
///
/// Referenced consistently by all LLM drivers, [ModelPolicy],
/// [ModelCatalogService], and [ContextWindowResolver].
final class ProviderEndpointRegistry {
  const ProviderEndpointRegistry._();

  static const String defaultLocalOllamaBaseUrl = 'http://localhost:11434';
  static const String defaultOllamaCloudBaseUrl = 'https://ollama.com';
  static const String defaultOpenRouterBaseUrl = 'https://openrouter.ai/api/v1';
  static const String defaultOpenAiBaseUrl = 'https://api.openai.com/v1';
  static const String defaultGeminiBaseUrl =
      'https://generativelanguage.googleapis.com';
  static const String defaultNousPortalBaseUrl =
      'https://inference-api.nousresearch.com/v1';
  static const String defaultOpenCodeGoBaseUrl =
      'https://opencode.ai/inference/go/openai/v1';

  static final RegExp _schemePattern = RegExp(r'^[a-zA-Z][a-zA-Z0-9+.-]*://');

  static final Map<LlmProviderId, ProviderEndpointSpec> specs =
      Map<LlmProviderId, ProviderEndpointSpec>.unmodifiable(
    <LlmProviderId, ProviderEndpointSpec>{
      LlmProviderId.localOllama: const ProviderEndpointSpec(
        providerId: LlmProviderId.localOllama,
        displayName: 'Ollama',
        defaultBaseUrl: defaultLocalOllamaBaseUrl,
        baseUrlEnvVar: 'OLLAMA_HOST',
        apiKeyEnvVars: <String>[],
        requiresApiKey: false,
      ),
      LlmProviderId.ollamaCloud: const ProviderEndpointSpec(
        providerId: LlmProviderId.ollamaCloud,
        displayName: 'Ollama',
        defaultBaseUrl: defaultOllamaCloudBaseUrl,
        baseUrlEnvVar: 'OLLAMA_CLOUD_HOST',
        apiKeyEnvVars: <String>['OLLAMA_API_KEY', 'OLLAMA_CLOUD_API_KEY'],
        requiresApiKey: true,
      ),
      LlmProviderId.openRouter: const ProviderEndpointSpec(
        providerId: LlmProviderId.openRouter,
        displayName: 'OpenRouter',
        defaultBaseUrl: defaultOpenRouterBaseUrl,
        baseUrlEnvVar: 'OPENROUTER_BASE_URL',
        apiKeyEnvVars: <String>['OPENROUTER_API_KEY'],
        requiresApiKey: true,
      ),
      LlmProviderId.openai: const ProviderEndpointSpec(
        providerId: LlmProviderId.openai,
        displayName: 'OpenAI',
        defaultBaseUrl: defaultOpenAiBaseUrl,
        baseUrlEnvVar: 'OPENAI_BASE_URL',
        apiKeyEnvVars: <String>['OPENAI_API_KEY'],
        requiresApiKey: true,
      ),
      LlmProviderId.gemini: const ProviderEndpointSpec(
        providerId: LlmProviderId.gemini,
        displayName: 'Gemini',
        defaultBaseUrl: defaultGeminiBaseUrl,
        baseUrlEnvVar: 'GEMINI_BASE_URL',
        apiKeyEnvVars: <String>['GEMINI_API_KEY', 'GOOGLE_API_KEY'],
        requiresApiKey: true,
      ),
      LlmProviderId.nousPortal: const ProviderEndpointSpec(
        providerId: LlmProviderId.nousPortal,
        displayName: 'Nous Portal',
        defaultBaseUrl: defaultNousPortalBaseUrl,
        baseUrlEnvVar: 'NOUS_BASE_URL',
        apiKeyEnvVars: <String>['NOUS_API_KEY'],
        requiresApiKey: true,
      ),
      LlmProviderId.opencodeGo: const ProviderEndpointSpec(
        providerId: LlmProviderId.opencodeGo,
        displayName: 'OpenCode Go',
        defaultBaseUrl: defaultOpenCodeGoBaseUrl,
        baseUrlEnvVar: 'OPENCODE_GO_BASE_URL',
        apiKeyEnvVars: <String>['OPENCODE_API_KEY', 'OPENCODE_GO_API_KEY'],
        requiresApiKey: true,
      ),
      LlmProviderId.openaiCompat: const ProviderEndpointSpec(
        providerId: LlmProviderId.openaiCompat,
        displayName: 'OpenAI-Compatible',
        defaultBaseUrl: null,
        baseUrlEnvVar: 'OPENAI_COMPAT_BASE_URL',
        apiKeyEnvVars: <String>['OPENAI_COMPAT_API_KEY'],
        requiresApiKey: false,
      ),
    },
  );

  /// Returns the [ProviderEndpointSpec] for [provider] (falls back to dynamic `openai-compat` spec).
  static ProviderEndpointSpec specFor(LlmProviderId provider) =>
      specs[provider] ?? ProviderEndpointSpec.dynamicOpenAiCompat(provider);

  /// Returns the default base URL for [provider], or `null` when required via config/env.
  static String? defaultBaseUrl(LlmProviderId provider) =>
      specFor(provider).defaultBaseUrl;

  /// Returns the base URL environment variable name for [provider].
  static String baseUrlEnvVar(LlmProviderId provider) =>
      specFor(provider).baseUrlEnvVar;

  /// Returns the API key environment variable names (in priority order) for [provider].
  static List<String> apiKeyEnvVars(LlmProviderId provider) =>
      specFor(provider).apiKeyEnvVars;

  /// Resolves an environment variable without leaking host [Platform.environment]
  /// when an isolated [envLoader] or [processEnvironment] is explicitly provided.
  static String? resolveEnv(
    String key, {
    LlmEnvLoader? envLoader,
    Map<String, String>? processEnvironment,
  }) {
    if (envLoader != null) {
      final fromLoader = _nonEmpty(envLoader.get(key));
      if (fromLoader != null) {
        return fromLoader;
      }
      if (processEnvironment != null) {
        return _nonEmpty(processEnvironment[key]);
      }
      return null;
    }
    final envMap = processEnvironment ?? Platform.environment;
    return _nonEmpty(envMap[key]);
  }

  /// Resolves the raw base URL string for [provider] according to precedence:
  /// `explicitBaseUrl` > (optional `configBaseUrl` if [configBeforeEnv]) >
  /// env var > (optional `configBaseUrl` if not [configBeforeEnv]) > `defaultBaseUrl`.
  static String? resolveRawBaseUrl(
    LlmProviderId provider, {
    String? explicitBaseUrl,
    String? configBaseUrl,
    bool configBeforeEnv = false,
    LlmEnvLoader? envLoader,
    Map<String, String>? processEnvironment,
  }) {
    final explicit = _nonEmpty(explicitBaseUrl);
    if (explicit != null) {
      return explicit;
    }
    final cfg = _nonEmpty(configBaseUrl);
    final envVarName = baseUrlEnvVar(provider);
    final env = envVarName.isEmpty
        ? null
        : resolveEnv(
            envVarName,
            envLoader: envLoader,
            processEnvironment: processEnvironment,
          );
    if (configBeforeEnv) {
      return cfg ?? env ?? defaultBaseUrl(provider);
    }
    return env ?? cfg ?? defaultBaseUrl(provider);
  }

  /// Resolves the API key for [provider] and registers any discovered secret in [redactor].
  static String? resolveApiKey(
    LlmProviderId provider, {
    String? explicitApiKey,
    LlmEnvLoader? envLoader,
    SecretRedactor? redactor,
    Map<String, String>? processEnvironment,
    List<String>? overrideEnvVars,
  }) {
    final explicit = _nonEmpty(explicitApiKey);
    if (explicit != null) {
      redactor?.registerSecret(explicit);
      return explicit;
    }
    final envVars = overrideEnvVars ?? apiKeyEnvVars(provider);
    for (final envKey in envVars) {
      final resolved = resolveEnv(
        envKey,
        envLoader: envLoader,
        processEnvironment: processEnvironment,
      );
      if (resolved != null) {
        redactor?.registerSecret(resolved);
        return resolved;
      }
    }
    return null;
  }

  /// Returns `true` when at least one configured API key env var exists in [envLoader].
  static bool hasConfiguredApiKey(
    LlmProviderId provider, {
    required LlmEnvLoader envLoader,
    List<String>? overrideEnvVars,
  }) {
    final envVars = overrideEnvVars ?? apiKeyEnvVars(provider);
    for (final envKey in envVars) {
      if (envLoader.isConfigured(envKey)) {
        return true;
      }
    }
    return false;
  }

  /// Normalizes a raw Ollama base URL (`0.0.0.0` / `[::]` -> `127.0.0.1`,
  /// strips trailing `/`, `/v1`, `/api/chat`) into the canonical root URI ([D-008], [D-1304]).
  static Uri normalizeOllamaRootUri(String rawBaseUrl) {
    var trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) {
      trimmed = defaultLocalOllamaBaseUrl;
    }

    final hasScheme = _schemePattern.hasMatch(trimmed);
    if (!hasScheme) {
      if (trimmed == '::') {
        trimmed = '[::]';
      }
      trimmed = 'http://$trimmed';
    }

    var uri = Uri.parse(trimmed);
    uri = _normalizeLoopbackHost(
      uri,
      defaultPortWhenMissingScheme: !hasScheme ? 11434 : null,
    );

    var path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/v1/systemone')) {
      path = _stripTrailingSlashes(
        path.substring(0, path.length - '/v1/systemone'.length),
      );
    } else if (path.endsWith('/systemone')) {
      path = _stripTrailingSlashes(
        path.substring(0, path.length - '/systemone'.length),
      );
    }
    if (path.endsWith('/api/chat')) {
      path = _stripTrailingSlashes(
        path.substring(0, path.length - '/api/chat'.length),
      );
    }
    if (path.endsWith('/v1')) {
      path = _stripTrailingSlashes(
        path.substring(0, path.length - '/v1'.length),
      );
    }

    return Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo.isEmpty ? null : uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: path,
    );
  }

  /// Normalizes a raw Ollama base URL into a specific native API endpoint
  /// (e.g. `/api/chat`, `/api/tags`, `/api/show`, `/api/ps`).
  static Uri normalizeOllamaEndpoint(String rawBaseUrl, String apiSuffix) {
    final root = normalizeOllamaRootUri(rawBaseUrl);
    return appendPath(root, apiSuffix);
  }

  /// Resolves the OpenRouter `/chat/completions` endpoint URI.
  static Uri normalizeOpenRouterChatUri(String rawBaseUrl) {
    final raw =
        rawBaseUrl.trim().isEmpty ? defaultOpenRouterBaseUrl : rawBaseUrl.trim();
    final uri = Uri.parse(raw);
    final path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/chat/completions')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/api/v1') || path.endsWith('/v1')) {
      return uri.replace(path: '$path/chat/completions');
    }
    return uri.replace(path: '$path/api/v1/chat/completions');
  }

  /// Resolves the Nous Portal `/v1/chat/completions` endpoint URI.
  static Uri normalizeNousPortalChatUri(String rawBaseUrl) {
    final raw =
        rawBaseUrl.trim().isEmpty ? defaultNousPortalBaseUrl : rawBaseUrl.trim();
    final uri = Uri.parse(raw);
    final path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/chat/completions')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/v1')) {
      return uri.replace(path: '$path/chat/completions');
    }
    return uri.replace(path: '$path/v1/chat/completions');
  }

  /// Resolves the OpenCode Go `/openai/v1/chat/completions` endpoint URI.
  ///
  /// Accepts the default `https://opencode.ai/inference/go/openai/v1`, the
  /// inference root `https://opencode.ai/inference/go`, legacy `/zen/go/v1`,
  /// or an explicit `/chat/completions` URL without path duplication.
  static Uri normalizeOpenCodeGoChatUri(String rawBaseUrl) {
    final raw = rawBaseUrl.trim().isEmpty
        ? defaultOpenCodeGoBaseUrl
        : rawBaseUrl.trim();
    final uri = Uri.parse(raw);
    final path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/chat/completions')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/openai/v1') || path.endsWith('/v1')) {
      return uri.replace(path: '$path/chat/completions');
    }
    return uri.replace(path: '$path/openai/v1/chat/completions');
  }

  /// Resolves the OpenCode Go `/v1/models` catalog endpoint URI.
  ///
  /// Maps `.../inference/go/openai/v1` (and `/chat/completions`) to
  /// `.../inference/go/v1/models` while preserving legacy `/v1` or custom
  /// `/models` proxy URLs.
  static Uri normalizeOpenCodeGoModelsUri(String rawBaseUrl) {
    var trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) {
      trimmed = defaultOpenCodeGoBaseUrl;
    } else if (!_schemePattern.hasMatch(trimmed)) {
      trimmed = 'https://$trimmed';
    }
    final uri = Uri.parse(trimmed);
    var path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/chat/completions')) {
      path = path.substring(0, path.length - '/chat/completions'.length);
    } else if (path.endsWith('/responses')) {
      path = path.substring(0, path.length - '/responses'.length);
    }
    if (path.endsWith('/models')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/openai/v1')) {
      final prefix = path.substring(0, path.length - '/openai/v1'.length);
      return uri.replace(path: '$prefix/v1/models');
    }
    if (path.endsWith('/v1')) {
      return uri.replace(path: '$path/models');
    }
    return uri.replace(path: '$path/v1/models');
  }

  /// Resolves the OpenAI `/v1/responses` endpoint URI (converting `/chat/completions` if provided).
  static Uri normalizeOpenAiResponsesUri(String rawBaseUrl) {
    final raw =
        rawBaseUrl.trim().isEmpty ? defaultOpenAiBaseUrl : rawBaseUrl.trim();
    final uri = Uri.parse(raw);
    final path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/responses')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/chat/completions')) {
      final prefix =
          path.substring(0, path.length - '/chat/completions'.length);
      return uri.replace(path: '$prefix/responses');
    }
    if (path.endsWith('/v1')) {
      return uri.replace(path: '$path/responses');
    }
    return uri.replace(path: '$path/v1/responses');
  }

  /// Normalizes a local/self-hosted or dynamic `openai-compat` base URL to
  /// `<normalized>/v1/chat/completions` without `/v1/v1` duplication.
  /// Throws [LlmDriverException] (`EINVAL`) when unset or invalid.
  static Uri normalizeOpenAiCompatChatUri(
    String rawBaseUrl, {
    bool normalizeLoopback = true,
    String? providerLabel,
  }) {
    final label = providerLabel ?? 'openai-compat';
    var trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_BASE_URL',
          message: 'Base URL is not configured for $label.',
          recoverable: true,
          hint: 'Set OPENAI_COMPAT_BASE_URL, --provider-url, or baseUrl in .agent_os/models.json.',
        ),
      );
    }
    if (normalizeLoopback && !trimmed.contains('://')) {
      if (trimmed == '::') {
        trimmed = '[::]';
      }
      trimmed = 'http://$trimmed';
    }
    var uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BASE_URL',
          message: 'Invalid base URL for $label: "$rawBaseUrl".',
          recoverable: true,
        ),
      );
    }
    if (normalizeLoopback) {
      uri = _normalizeLoopbackHost(uri);
    }

    final path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/chat/completions')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/v1')) {
      return uri.replace(path: '$path/chat/completions');
    }
    return uri.replace(path: '$path/v1/chat/completions');
  }

  /// Derives the server root URI (without `/v1` or `/chat/completions`) for `openai-compat` `/props` probing.
  static Uri deriveOpenAiCompatRootUri(
    String rawBaseUrl, {
    bool normalizeLoopback = true,
  }) {
    final chatUri = normalizeOpenAiCompatChatUri(
      rawBaseUrl,
      normalizeLoopback: normalizeLoopback,
    );
    var path = chatUri.path;
    if (path.endsWith('/chat/completions')) {
      path = path.substring(0, path.length - '/chat/completions'.length);
    }
    if (path.endsWith('/v1')) {
      path = path.substring(0, path.length - '/v1'.length);
    }
    return chatUri.replace(path: path);
  }

  /// Resolves the Gemini `v1beta` generate/stream endpoint without any `?key=` query parameter.
  static Uri normalizeGeminiGenerateUri(
    String rawBaseUrl,
    String modelName, {
    required bool stream,
  }) {
    final uri = _parseGeminiBaseUri(rawBaseUrl);
    final path = _stripTrailingSlashes(uri.path);
    var cleanModel = modelName.trim();
    if (cleanModel.startsWith('models/')) {
      cleanModel = cleanModel.substring('models/'.length);
    }
    final action = stream ? 'streamGenerateContent' : 'generateContent';
    final targetPath = path.endsWith('/v1beta')
        ? '$path/models/$cleanModel:$action'
        : '$path/v1beta/models/$cleanModel:$action';
    if (stream) {
      final mergedQuery = Map<String, String>.from(uri.queryParameters);
      mergedQuery.remove('key');
      mergedQuery['alt'] = 'sse';
      return uri.replace(path: targetPath, queryParameters: mergedQuery);
    }
    return _stripKeyQueryParam(uri, targetPath);
  }

  /// Resolves the Gemini `v1beta/cachedContents` collection endpoint without `?key=`.
  static Uri normalizeGeminiCachedContentsUri(String rawBaseUrl) {
    final uri = _parseGeminiBaseUri(rawBaseUrl);
    final path = _stripTrailingSlashes(uri.path);
    final targetPath = path.endsWith('/v1beta')
        ? '$path/cachedContents'
        : '$path/v1beta/cachedContents';
    return _stripKeyQueryParam(uri, targetPath);
  }

  /// Resolves a Gemini `v1beta/{resourceName}` cachedContent resource endpoint without `?key=`.
  static Uri normalizeGeminiCachedContentResourceUri(
    String rawBaseUrl,
    String resourceName,
  ) {
    final uri = _parseGeminiBaseUri(rawBaseUrl);
    final path = _stripTrailingSlashes(uri.path);
    var cleanName = resourceName.trim();
    while (cleanName.startsWith('/')) {
      cleanName = cleanName.substring(1);
    }
    final targetPath = path.endsWith('/v1beta')
        ? '$path/$cleanName'
        : '$path/v1beta/$cleanName';
    return _stripKeyQueryParam(uri, targetPath);
  }

  /// Resolves the Gemini `v1beta/models` catalog endpoint without `?key=`.
  static Uri normalizeGeminiModelsUri(String rawBaseUrl) {
    final uri = _parseGeminiBaseUri(rawBaseUrl);
    final path = _stripTrailingSlashes(uri.path);
    final String targetPath;
    if (path.endsWith('/v1beta/models') || path.endsWith('/models')) {
      targetPath = path;
    } else if (path.endsWith('/v1beta')) {
      targetPath = '$path/models';
    } else {
      targetPath = '$path/v1beta/models';
    }
    return _stripKeyQueryParam(uri, targetPath);
  }

  /// Resolves the Ollama `/v1/systemone` Decisions endpoint URI without `/v1/v1` duplication ([D-3004]).
  static Uri normalizeOllamaDecisionsUri(String rawBaseUrl) {
    return normalizeOllamaEndpoint(rawBaseUrl, '/v1/systemone');
  }

  /// Resolves the Gemini `v1beta/decisions` endpoint URI without any `?key=` query parameter ([D-3004]).
  static Uri normalizeGeminiDecisionsUri(String rawBaseUrl) {
    final uri = _parseGeminiBaseUri(rawBaseUrl);
    final path = _stripTrailingSlashes(uri.path);
    final String targetPath;
    if (path.endsWith('/v1beta/decisions') || path.endsWith('/decisions')) {
      targetPath = path;
    } else if (path.endsWith('/v1beta')) {
      targetPath = '$path/decisions';
    } else {
      targetPath = '$path/v1beta/decisions';
    }
    return _stripKeyQueryParam(uri, targetPath);
  }

  /// Resolves the OpenAI `/v1/decisions` endpoint URI ([D-3004]).
  static Uri normalizeOpenAiDecisionsUri(String rawBaseUrl) {
    final raw =
        rawBaseUrl.trim().isEmpty ? defaultOpenAiBaseUrl : rawBaseUrl.trim();
    final uri = Uri.parse(raw);
    var path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/decisions')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/chat/completions')) {
      path = path.substring(0, path.length - '/chat/completions'.length);
    } else if (path.endsWith('/responses')) {
      path = path.substring(0, path.length - '/responses'.length);
    }
    if (path.endsWith('/v1')) {
      return uri.replace(path: '$path/decisions');
    }
    return uri.replace(path: '$path/v1/decisions');
  }

  /// Resolves the OpenRouter `/api/v1/decisions` endpoint URI ([D-3004]).
  static Uri normalizeOpenRouterDecisionsUri(String rawBaseUrl) {
    final raw =
        rawBaseUrl.trim().isEmpty ? defaultOpenRouterBaseUrl : rawBaseUrl.trim();
    final uri = Uri.parse(raw);
    var path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/decisions')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/chat/completions')) {
      path = path.substring(0, path.length - '/chat/completions'.length);
    }
    if (path.endsWith('/api/v1') || path.endsWith('/v1')) {
      return uri.replace(path: '$path/decisions');
    }
    return uri.replace(path: '$path/api/v1/decisions');
  }

  /// Resolves an `openai-compat` Decisions endpoint URI for either the `systemone`
  /// (`POST <base>/v1/systemone`) or `openai_decisions` (`POST <base>/v1/decisions`)
  /// dialect without duplicating `/v1` or altering explicit model-run paths ([D-3004]).
  static Uri normalizeOpenAiCompatDecisionsUri(
    String rawBaseUrl, {
    bool openAiDecisionsDialect = false,
    bool normalizeLoopback = false,
  }) {
    var trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) {
      throw const LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'MISSING_BASE_URL',
          message: 'Base URL is not configured for openai-compat Decisions.',
          recoverable: false,
        ),
      );
    }
    if (normalizeLoopback && !trimmed.contains('://')) {
      if (trimmed == '::') {
        trimmed = '[::]';
      }
      trimmed = 'http://$trimmed';
    }
    var uri = Uri.tryParse(trimmed);
    if (uri == null || !uri.hasScheme || uri.host.isEmpty) {
      throw LlmDriverException(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_BASE_URL',
          message: 'Invalid openai-compat Decisions base URL: "$rawBaseUrl".',
          recoverable: false,
        ),
      );
    }
    if (normalizeLoopback) {
      uri = _normalizeLoopbackHost(uri);
    }

    var path = _stripTrailingSlashes(uri.path);
    final suffix = openAiDecisionsDialect ? '/decisions' : '/systemone';
    if (path.endsWith('/systemone') ||
        path.endsWith('/decisions') ||
        path.contains('/ai/run/')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/chat/completions')) {
      path = path.substring(0, path.length - '/chat/completions'.length);
    } else if (path.endsWith('/responses')) {
      path = path.substring(0, path.length - '/responses'.length);
    }
    if (path.endsWith('/v1') || path.endsWith('/api/v1')) {
      return uri.replace(path: '$path$suffix');
    }
    return uri.replace(path: '$path/v1$suffix');
  }

  /// Computes a canonical `scheme://host:effectivePort` origin key for [uri] ([D-3005]).
  static String normalizeOriginKey(Uri uri) {
    final scheme = uri.scheme.toLowerCase();
    final host = uri.host.toLowerCase();
    final port = uri.hasPort ? uri.port : (scheme == 'https' ? 443 : 80);
    return '$scheme://$host:$port';
  }

  /// Resolves the model catalog/listing URI for [provider] from [rawBaseUrl].
  static Uri normalizeModelsCatalogUri(
    LlmProviderId provider,
    String rawBaseUrl,
  ) {
    return LlmProviderRegistry.strategyFor(provider)
        .normalizeModelsCatalogUri(rawBaseUrl);
  }

  /// Appends [suffix] (starting with `/`) onto [root] after trimming trailing slashes.
  static Uri appendPath(Uri root, String suffix) {
    final base = _stripTrailingSlashes(root.path);
    return root.replace(path: '$base$suffix');
  }

  static Uri _parseGeminiBaseUri(String rawBaseUrl) {
    var trimmed = rawBaseUrl.trim();
    if (trimmed.isEmpty) {
      trimmed = defaultGeminiBaseUrl;
    } else if (!_schemePattern.hasMatch(trimmed)) {
      trimmed = 'https://$trimmed';
    }
    return Uri.parse(trimmed);
  }

  /// Normalizes a v1/api/v1 OpenAI-style `/models` catalog URI.
  static Uri normalizeV1ModelsUri(
    String rawBaseUrl, {
    required String defaultApiPrefix,
    required String defaultScheme,
    bool normalizeLoopback = false,
  }) {
    var trimmed = rawBaseUrl.trim();
    if (!_schemePattern.hasMatch(trimmed)) {
      if (normalizeLoopback && trimmed == '::') {
        trimmed = '[::]';
      }
      trimmed = '$defaultScheme://$trimmed';
    }
    var uri = Uri.parse(trimmed);
    if (normalizeLoopback) {
      uri = _normalizeLoopbackHost(uri);
    }
    var path = _stripTrailingSlashes(uri.path);
    if (path.endsWith('/chat/completions')) {
      path = path.substring(0, path.length - '/chat/completions'.length);
    } else if (path.endsWith('/responses')) {
      path = path.substring(0, path.length - '/responses'.length);
    }
    if (path.endsWith('/models')) {
      return uri.replace(path: path);
    }
    if (path.endsWith('/api/v1') || path.endsWith('/v1')) {
      return uri.replace(path: '$path/models');
    }
    return uri.replace(path: '$path$defaultApiPrefix/models');
  }

  static Uri _normalizeLoopbackHost(
    Uri uri, {
    int? defaultPortWhenMissingScheme,
  }) {
    final hostLower = uri.host.toLowerCase();
    if (hostLower == '0.0.0.0' || hostLower == '::' || hostLower == '[::]') {
      return uri.replace(
        host: '127.0.0.1',
        port: (defaultPortWhenMissingScheme != null && !uri.hasPort)
            ? defaultPortWhenMissingScheme
            : uri.port,
      );
    }
    return uri;
  }

  static Uri _stripKeyQueryParam(Uri uri, String targetPath) {
    final mergedQuery = Map<String, String>.from(uri.queryParameters);
    mergedQuery.remove('key');
    return Uri(
      scheme: uri.scheme,
      userInfo: uri.userInfo,
      host: uri.host,
      port: uri.hasPort ? uri.port : null,
      path: targetPath,
      queryParameters: mergedQuery.isEmpty ? null : mergedQuery,
    );
  }

  static String _stripTrailingSlashes(String path) {
    var result = path;
    while (result.endsWith('/')) {
      result = result.substring(0, result.length - 1);
    }
    return result;
  }

  static String? _nonEmpty(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
