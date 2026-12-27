import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/host_path_utils.dart';
import 'llm_env_loader.dart';
import 'provider_endpoint_registry.dart';

/// Per-provider configuration loaded from `.agent_os/models.json` ([D-406], [D-407], [D-816]).
class ProviderModelsConfig {
  ProviderModelsConfig({
    required this.provider,
    this.enable = true,
    this.autoFetch = true,
    List<String> models = const <String>[],
    String? baseUrl,
    this.maxConcurrentRequests,
  })  : models = List<String>.unmodifiable(models),
        baseUrl = _normalizeOptionalString(baseUrl);

  /// Returns the default configuration for [provider] (`enable: true`, `autoFetch: true`, `models: []`).
  factory ProviderModelsConfig.defaults(LlmProviderId provider) {
    return ProviderModelsConfig(provider: provider);
  }

  /// Default concurrency limit for [provider] when `maxConcurrentRequests` is omitted ([D-816] §4.2).
  ///
  /// Local/compatible providers default to `1`; cloud providers default to `4`.
  static int defaultMaxConcurrentRequests(LlmProviderId provider) {
    return switch (provider) {
      LlmProviderId.localOllama || LlmProviderId.openaiCompat => 1,
      LlmProviderId.ollamaCloud ||
      LlmProviderId.openRouter ||
      LlmProviderId.openai ||
      LlmProviderId.gemini ||
      LlmProviderId.nousPortal ||
      LlmProviderId.opencodeGo =>
        4,
    };
  }

  final LlmProviderId provider;
  final bool enable;
  final bool autoFetch;
  final List<String> models;
  final String? baseUrl;

  /// Optional explicit positive integer concurrency limit for `ProviderExecutionQueue` ([D-816]).
  final int? maxConcurrentRequests;

  /// Effective concurrency limit (configured positive integer or provider default).
  int get effectiveMaxConcurrentRequests =>
      (maxConcurrentRequests != null && maxConcurrentRequests! > 0)
          ? maxConcurrentRequests!
          : defaultMaxConcurrentRequests(provider);

  /// Normalizes a manual model entry by stripping a leading `<provider.id>/` prefix if present ([D-406]).
  static String normalizeModelName(LlmProviderId provider, String raw) {
    final trimmed = raw.trim();
    if (trimmed.isEmpty) {
      return '';
    }
    final prefix = '${provider.id}/';
    if (trimmed.startsWith(prefix)) {
      return trimmed.substring(prefix.length).trim();
    }
    return trimmed;
  }

  static String? _normalizeOptionalString(String? raw) {
    if (raw == null) {
      return null;
    }
    final trimmed = raw.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}

/// Wire dialect selector for `openai-compat` Decisions endpoints ([D-3001], [D-3004]).
enum DecisionWireFormat {
  /// Defaults to `systemone` for `openai-compat`; native wire for built-in providers.
  auto('auto'),

  /// `POST <base>/v1/systemone` (Ollama / TypeSafe Jev / vLLM v0.32.0+ / Self-hosted Clef / LiteLLM).
  systemone('systemone'),

  /// `POST <base>/v1/decisions` (OpenAI / LiteLLM unified `/v1/decisions` route).
  openaiDecisions('openai_decisions');

  const DecisionWireFormat(this.wireValue);
  final String wireValue;

  static DecisionWireFormat? tryParse(String raw) {
    return switch (raw.trim().toLowerCase()) {
      'auto' => DecisionWireFormat.auto,
      'systemone' => DecisionWireFormat.systemone,
      'openai_decisions' => DecisionWireFormat.openaiDecisions,
      _ => null,
    };
  }
}

/// System-wide Decision model configuration parsed from top-level `"decision"`
/// in `.agent_os/models.json` ([D-3001]).
final class DecisionModelConfig {
  const DecisionModelConfig({
    this.enable = true,
    required this.model,
    this.baseUrl,
    this.apiKeyEnv,
    this.wireFormat = DecisionWireFormat.auto,
    this.maxQuestionsPerCall,
    this.maxConcurrency,
  });

  final bool enable;
  final ModelIdentifier model;
  final String? baseUrl;
  final String? apiKeyEnv;
  final DecisionWireFormat wireFormat;
  final int? maxQuestionsPerCall;
  final int? maxConcurrency;

  /// Resolves the effective wire dialect (`auto` -> `systemone` on `openai-compat`).
  DecisionWireFormat get effectiveOpenAiCompatWireFormat =>
      wireFormat == DecisionWireFormat.openaiDecisions
          ? DecisionWireFormat.openaiDecisions
          : DecisionWireFormat.systemone;
}

/// Parsed `.agent_os/models.json` configuration across all supported providers ([D-406], [D-3001]).
class ModelsConfig {
  ModelsConfig({
    Map<LlmProviderId, ProviderModelsConfig> providers =
        const <LlmProviderId, ProviderModelsConfig>{},
    this.decision,
  }) : _providers = Map<LlmProviderId, ProviderModelsConfig>.unmodifiable(
          <LlmProviderId, ProviderModelsConfig>{
            for (final id in LlmProviderId.values)
              id: providers[id] ?? ProviderModelsConfig.defaults(id),
          },
        );

  /// Default configuration where all providers have `enable: true`, `autoFetch: true`, `models: []`.
  factory ModelsConfig.defaults() => ModelsConfig();

  static const Set<String> _forbiddenDecisionSecretKeys = <String>{
    'apikey',
    'api_key',
    'token',
    'access_token',
    'secret',
    'authorization',
    'bearer',
  };

  static final RegExp _envVarNamePattern =
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]{0,127}$');

  final Map<LlmProviderId, ProviderModelsConfig> _providers;

  /// Optional system-wide Decision model configuration parsed from top-level `"decision"` ([D-3001]).
  final DecisionModelConfig? decision;

  UnmodifiableMapView<LlmProviderId, ProviderModelsConfig> get providers =>
      UnmodifiableMapView<LlmProviderId, ProviderModelsConfig>(_providers);

  /// Returns the configuration for [provider].
  ProviderModelsConfig forProvider(LlmProviderId provider) =>
      _providers[provider] ?? ProviderModelsConfig.defaults(provider);

  /// Parses [rawJson] into a [ModelsConfigLoadResult] without throwing on syntax or schema errors ([D-406]).
  static ModelsConfigLoadResult parseJsonString(
    String rawJson, {
    String? sourcePath,
  }) {
    final warnings = <String>[];
    final Object? decoded;
    try {
      decoded = jsonDecode(rawJson);
    } on FormatException catch (e) {
      warnings.add(
        'Invalid JSON syntax in ${sourcePath ?? 'models.json'}: ${e.message}. Falling back to defaults.',
      );
      return ModelsConfigLoadResult(
        config: ModelsConfig.defaults(),
        sourcePath: sourcePath,
        warnings: warnings,
      );
    } catch (e) {
      warnings.add(
        'Failed to decode ${sourcePath ?? 'models.json'}: $e. Falling back to defaults.',
      );
      return ModelsConfigLoadResult(
        config: ModelsConfig.defaults(),
        sourcePath: sourcePath,
        warnings: warnings,
      );
    }

    if (decoded is! Map) {
      warnings.add(
        'Root of ${sourcePath ?? 'models.json'} must be a JSON object. Falling back to defaults.',
      );
      return ModelsConfigLoadResult(
        config: ModelsConfig.defaults(),
        sourcePath: sourcePath,
        warnings: warnings,
      );
    }

    final parsedProviders = <LlmProviderId, ProviderModelsConfig>{};
    final rawProviders = decoded['providers'];
    if (rawProviders != null && rawProviders is! Map) {
      warnings.add(
        '"providers" in ${sourcePath ?? 'models.json'} must be a JSON object. Falling back to defaults.',
      );
    } else if (rawProviders is Map) {
      for (final entry in rawProviders.entries) {
        final rawKey = entry.key.toString();
        final providerId = LlmProviderId.tryParse(rawKey);
        if (providerId == null) {
          warnings.add(
            'Unknown provider "$rawKey" in ${sourcePath ?? 'models.json'}; ignoring.',
          );
          continue;
        }

        final rawCfg = entry.value;
        if (rawCfg is! Map) {
          warnings.add(
            'Configuration for provider "$rawKey" in ${sourcePath ?? 'models.json'} must be a JSON object; ignoring.',
          );
          continue;
        }

        var enable = true;
        final rawEnable = rawCfg['enable'];
        if (rawEnable != null) {
          if (rawEnable is bool) {
            enable = rawEnable;
          } else {
            warnings.add(
              'Field "providers.$rawKey.enable" must be a boolean; defaulting to true.',
            );
          }
        }

        var autoFetch = true;
        final rawAutoFetch = rawCfg['autoFetch'];
        if (rawAutoFetch != null) {
          if (rawAutoFetch is bool) {
            autoFetch = rawAutoFetch;
          } else {
            warnings.add(
              'Field "providers.$rawKey.autoFetch" must be a boolean; defaulting to true.',
            );
          }
        }

        String? baseUrl;
        final rawBaseUrl = rawCfg['baseUrl'];
        if (rawBaseUrl != null) {
          if (rawBaseUrl is String) {
            final trimmed = rawBaseUrl.trim();
            if (trimmed.isNotEmpty) {
              baseUrl = trimmed;
            }
          } else {
            warnings.add(
              'Field "providers.$rawKey.baseUrl" must be a string; ignoring.',
            );
          }
        }

        final normalizedModels = <String>[];
        final seenModels = <String>{};
        final rawModels = rawCfg['models'];
        if (rawModels != null) {
          if (rawModels is List) {
            for (var i = 0; i < rawModels.length; i++) {
              final item = rawModels[i];
              if (item is! String) {
                warnings.add(
                  'Entry "providers.$rawKey.models[$i]" must be a string; ignoring.',
                );
                continue;
              }
              final normalized =
                  ProviderModelsConfig.normalizeModelName(providerId, item);
              if (normalized.isNotEmpty && seenModels.add(normalized)) {
                normalizedModels.add(normalized);
              }
            }
          } else {
            warnings.add(
              'Field "providers.$rawKey.models" must be an array of strings; defaulting to [].',
            );
          }
        }

        int? maxConcurrentRequests;
        final rawMaxConc = rawCfg['maxConcurrentRequests'];
        if (rawMaxConc != null) {
          if (rawMaxConc is int && rawMaxConc > 0) {
            maxConcurrentRequests = rawMaxConc;
          } else {
            final fallback =
                ProviderModelsConfig.defaultMaxConcurrentRequests(providerId);
            warnings.add(
              'INVALID_MAX_CONCURRENT_REQUESTS: Field "providers.$rawKey.maxConcurrentRequests" ($rawMaxConc) must be a positive integer; falling back to default $fallback.',
            );
          }
        }

        parsedProviders[providerId] = ProviderModelsConfig(
          provider: providerId,
          enable: enable,
          autoFetch: autoFetch,
          models: normalizedModels,
          baseUrl: baseUrl,
          maxConcurrentRequests: maxConcurrentRequests,
        );
      }
    }

    final parsedDecision = _parseDecisionConfig(
      decoded['decision'],
      warnings: warnings,
      sourcePath: sourcePath,
    );

    return ModelsConfigLoadResult(
      config: ModelsConfig(
        providers: parsedProviders,
        decision: parsedDecision,
      ),
      sourcePath: sourcePath,
      warnings: warnings,
    );
  }

  static DecisionModelConfig? _parseDecisionConfig(
    Object? rawDecision, {
    required List<String> warnings,
    String? sourcePath,
  }) {
    if (rawDecision == null) {
      return null;
    }
    final label = sourcePath ?? 'models.json';

    if (rawDecision is String) {
      final parsedModel = ModelIdentifier.parse(rawDecision.trim());
      if (!parsedModel.ok || parsedModel.value == null) {
        warnings.add(
          'INVALID_DECISION_MODEL: Invalid "decision" model identifier in $label: ${parsedModel.error?.message ?? 'invalid format'}. Disabling decision.',
        );
        return null;
      }
      return DecisionModelConfig(model: parsedModel.value!);
    }

    if (rawDecision is! Map) {
      warnings.add(
        'INVALID_DECISION_CONFIG: Top-level "decision" in $label must be a model string or JSON object. Disabling decision.',
      );
      return null;
    }

    // Reject raw secret keys unconditionally without echoing any raw value into warnings ([D-3001]).
    for (final entry in rawDecision.entries) {
      final rawKey = entry.key.toString();
      if (_forbiddenDecisionSecretKeys.contains(rawKey.trim().toLowerCase())) {
        warnings.add(
          'RAW_API_KEY_FORBIDDEN_IN_MODELS_JSON: Raw secret key "$rawKey" is forbidden in decision config; use "apiKeyEnv" referencing an environment variable instead. Disabling decision.',
        );
        return null;
      }
    }

    var enable = true;
    final rawEnable = rawDecision['enable'];
    if (rawEnable != null) {
      if (rawEnable is bool) {
        enable = rawEnable;
      } else {
        warnings.add(
          'INVALID_DECISION_CONFIG: Field "decision.enable" in $label must be a boolean. Disabling decision.',
        );
        return null;
      }
    }

    final rawModel = rawDecision['model'];
    if (rawModel == null) {
      if (!enable) {
        return null;
      }
      warnings.add(
        'INVALID_DECISION_MODEL: Field "decision.model" in $label is required. Disabling decision.',
      );
      return null;
    }
    if (rawModel is! String) {
      warnings.add(
        'INVALID_DECISION_MODEL: Field "decision.model" in $label must be a string. Disabling decision.',
      );
      return null;
    }
    final parsedModel = ModelIdentifier.parse(rawModel.trim());
    if (!parsedModel.ok || parsedModel.value == null) {
      warnings.add(
        'INVALID_DECISION_MODEL: Field "decision.model" in $label is invalid: ${parsedModel.error?.message ?? 'invalid format'}. Disabling decision.',
      );
      return null;
    }

    String? baseUrl;
    final rawBaseUrl = rawDecision['baseUrl'];
    if (rawBaseUrl != null) {
      if (rawBaseUrl is! String) {
        warnings.add(
          'INVALID_DECISION_CONFIG: Field "decision.baseUrl" in $label must be a string. Disabling decision.',
        );
        return null;
      }
      final trimmed = rawBaseUrl.trim();
      if (trimmed.isNotEmpty) {
        baseUrl = trimmed;
      }
    }

    String? apiKeyEnv;
    final rawApiKeyEnv = rawDecision['apiKeyEnv'];
    if (rawApiKeyEnv != null) {
      if (rawApiKeyEnv is! String) {
        warnings.add(
          'INVALID_DECISION_API_KEY_ENV: Field "decision.apiKeyEnv" in $label must be a string environment variable name. Disabling decision.',
        );
        return null;
      }
      final trimmed = rawApiKeyEnv.trim();
      if (!_envVarNamePattern.hasMatch(trimmed)) {
        warnings.add(
          'INVALID_DECISION_API_KEY_ENV: Field "decision.apiKeyEnv" in $label must be a valid environment variable name (^[A-Za-z_][A-Za-z0-9_]{0,127}\$). Disabling decision.',
        );
        return null;
      }
      apiKeyEnv = trimmed;
    }

    var wireFormat = DecisionWireFormat.auto;
    final rawWireFormat = rawDecision['wireFormat'];
    if (rawWireFormat != null) {
      if (rawWireFormat is! String) {
        warnings.add(
          'INVALID_DECISION_WIRE_FORMAT: Field "decision.wireFormat" in $label must be a string ("auto", "systemone", or "openai_decisions"). Disabling decision.',
        );
        return null;
      }
      final parsedWire = DecisionWireFormat.tryParse(rawWireFormat);
      if (parsedWire == null) {
        warnings.add(
          'INVALID_DECISION_WIRE_FORMAT: Unsupported "decision.wireFormat" "$rawWireFormat" in $label. Disabling decision.',
        );
        return null;
      }
      wireFormat = parsedWire;
    }

    int? maxQuestionsPerCall;
    final rawMaxQuestions = rawDecision['maxQuestionsPerCall'];
    if (rawMaxQuestions != null) {
      if (rawMaxQuestions is int &&
          rawMaxQuestions >= 1 &&
          rawMaxQuestions <= 1000) {
        maxQuestionsPerCall = rawMaxQuestions;
      } else {
        warnings.add(
          'INVALID_DECISION_MAX_QUESTIONS: Field "decision.maxQuestionsPerCall" in $label must be an integer in 1..1000; using provider default.',
        );
      }
    }

    int? maxConcurrency;
    final rawMaxConcurrency = rawDecision['maxConcurrency'];
    if (rawMaxConcurrency != null) {
      if (rawMaxConcurrency is int &&
          rawMaxConcurrency >= 1 &&
          rawMaxConcurrency <= 64) {
        maxConcurrency = rawMaxConcurrency;
      } else {
        warnings.add(
          'INVALID_DECISION_MAX_CONCURRENCY: Field "decision.maxConcurrency" in $label must be an integer in 1..64; using bucket default.',
        );
      }
    }

    return DecisionModelConfig(
      enable: enable,
      model: parsedModel.value!,
      baseUrl: baseUrl,
      apiKeyEnv: apiKeyEnv,
      wireFormat: wireFormat,
      maxQuestionsPerCall: maxQuestionsPerCall,
      maxConcurrency: maxConcurrency,
    );
  }
}

/// Result of loading `.agent_os/models.json`, including non-fatal structured warnings ([D-406]).
class ModelsConfigLoadResult {
  ModelsConfigLoadResult({
    required this.config,
    required this.sourcePath,
    List<String> warnings = const <String>[],
  }) : warnings = List<String>.unmodifiable(warnings);

  final ModelsConfig config;
  final String? sourcePath;
  final List<String> warnings;

  bool get hasWarnings => warnings.isNotEmpty;
  bool get loadedFromFile => sourcePath != null;
}

/// Loads `.agent_os/models.json` in precedence order ([D-406], [D-803], [D-1502]):
/// 1. `<sessionCwd>/.agent_os/models.json`
/// 2. `<inferredMainRepoRoot(sessionCwd)>/.agent_os/models.json` (when [sessionCwd] is an isolated `.agent_os/ws/<wsName>` workspace)
/// 3. `<agentHomeDir>/.agent_os/models.json` (when [agentHomeDir] is provided)
/// 4. `<fallbackConfigDir>/.agent_os/models.json` (when [fallbackConfigDir] is provided, e.g. `--fallback-cwd`)
/// 5. `<Directory.current>/.agent_os/models.json`
/// 6. Built-in defaults when absent.
class ModelsConfigLoader {
  ModelsConfigLoader({
    this.sessionCwd,
    this.agentHomeDir,
    this.fallbackConfigDir,
    String? currentDirectoryPath,
  }) : _currentDirectoryPath = currentDirectoryPath ?? Directory.current.path;

  final String? sessionCwd;
  final String? agentHomeDir;
  final String? fallbackConfigDir;
  final String _currentDirectoryPath;

  /// Resolves and parses `.agent_os/models.json` without throwing on missing or invalid files.
  ModelsConfigLoadResult load() {
    final candidates = <String>[];
    void addCandidate(String? root) {
      if (root == null || root.trim().isEmpty) {
        return;
      }
      final candidate = p.normalize(
        p.join(root.trim(), '.agent_os', 'models.json'),
      );
      if (!candidates.any((existing) => HostPathUtils.pathsEqual(existing, candidate))) {
        candidates.add(candidate);
      }
    }

    addCandidate(sessionCwd);
    if (sessionCwd != null && sessionCwd!.trim().isNotEmpty) {
      final inferredParent = HostPathUtils.inferMainRepositoryRoot(sessionCwd!);
      if (!HostPathUtils.pathsEqual(
        inferredParent,
        sessionCwd!,
        makeAbsolute: true,
      )) {
        addCandidate(inferredParent);
      }
    }
    addCandidate(agentHomeDir);
    addCandidate(fallbackConfigDir);
    addCandidate(_currentDirectoryPath);

    for (final candidate in candidates) {
      final file = File(candidate);
      if (!file.existsSync()) {
        continue;
      }
      try {
        final content = file.readAsStringSync();
        return ModelsConfig.parseJsonString(content, sourcePath: candidate);
      } catch (e) {
        return ModelsConfigLoadResult(
          config: ModelsConfig.defaults(),
          sourcePath: candidate,
          warnings: <String>[
            'Failed to read $candidate: $e. Falling back to defaults.',
          ],
        );
      }
    }

    return ModelsConfigLoadResult(
      config: ModelsConfig.defaults(),
      sourcePath: null,
    );
  }
}

/// Evaluates provider enablement and model allowlists ([D-407]).
class ModelPolicy {
  ModelPolicy({
    required this.config,
    required this.envLoader,
    String? explicitOpenAiCompatBaseUrl,
  }) : explicitOpenAiCompatBaseUrl =
            ProviderModelsConfig._normalizeOptionalString(
          explicitOpenAiCompatBaseUrl,
        );

  /// Convenience factory loading `.agent_os/models.json` and `.env` for [sessionCwd] and optional [agentHomeDir].
  factory ModelPolicy.fromEnvironment({
    ModelsConfig? config,
    LlmEnvLoader? envLoader,
    String? sessionCwd,
    String? agentHomeDir,
    String? currentDirectoryPath,
    String? explicitOpenAiCompatBaseUrl,
  }) {
    final effectiveConfig = config ??
        ModelsConfigLoader(
          sessionCwd: sessionCwd,
          agentHomeDir: agentHomeDir,
          currentDirectoryPath: currentDirectoryPath,
        ).load().config;
    final effectiveEnv = envLoader ??
        LlmEnvLoader(
          sessionCwd: sessionCwd,
          agentHomeDir: agentHomeDir,
          currentDirectoryPath: currentDirectoryPath,
        );
    return ModelPolicy(
      config: effectiveConfig,
      envLoader: effectiveEnv,
      explicitOpenAiCompatBaseUrl: explicitOpenAiCompatBaseUrl,
    );
  }

  final ModelsConfig config;
  final LlmEnvLoader envLoader;
  final String? explicitOpenAiCompatBaseUrl;

  /// Returns the [ProviderModelsConfig] for [provider].
  ProviderModelsConfig configFor(LlmProviderId provider) =>
      config.forProvider(provider);

  /// Resolves `openai-compat` baseUrl by precedence:
  /// explicit arg > `OPENAI_COMPAT_BASE_URL` > `models.json` `baseUrl`.
  String? resolveOpenAiCompatBaseUrl() {
    return ProviderEndpointRegistry.resolveRawBaseUrl(
      LlmProviderId.openaiCompat,
      explicitBaseUrl: explicitOpenAiCompatBaseUrl,
      configBaseUrl: configFor(LlmProviderId.openaiCompat).baseUrl,
      configBeforeEnv: false,
      envLoader: envLoader,
    );
  }

  /// Returns whether [provider] is enabled after applying `enable` and credential/URL rules ([D-407]).
  bool isProviderEnabled(LlmProviderId provider) {
    if (!configFor(provider).enable) {
      return false;
    }
    if (provider == LlmProviderId.localOllama) {
      return true;
    }
    if (provider == LlmProviderId.openaiCompat) {
      return resolveOpenAiCompatBaseUrl() != null;
    }
    return ProviderEndpointRegistry.hasConfiguredApiKey(
      provider,
      envLoader: envLoader,
    );
  }

  /// Validates whether [model] is allowed under this policy, returning `EINVAL` if rejected ([D-407]).
  SyscallError? validateModel(ModelIdentifier model) {
    if (!isProviderEnabled(model.provider)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'PROVIDER_DISABLED',
        message:
            'Provider "${model.provider.id}" is disabled or missing credentials/baseUrl.',
        recoverable: true,
      );
    }
    final providerCfg = configFor(model.provider);
    if (!providerCfg.autoFetch &&
        !providerCfg.models.contains(model.modelName)) {
      return SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'MODEL_NOT_ALLOWED',
        message:
            'Model "${model.canonicalId}" is not in the configured models list for "${model.provider.id}".',
        recoverable: true,
      );
    }
    return null;
  }

  /// Merges [manualEntries] first followed by non-duplicate [fetchedEntries] ([D-407]).
  ///
  /// When [provider] is disabled, returns an empty list. When `autoFetch` is `false`,
  /// [fetchedEntries] are ignored.
  List<T> mergeCatalogEntries<T>({
    required LlmProviderId provider,
    required List<T> manualEntries,
    required List<T> fetchedEntries,
    required String Function(T entry) canonicalIdOf,
  }) {
    if (!isProviderEnabled(provider)) {
      return <T>[];
    }
    final result = <T>[];
    final seenIds = <String>{};
    for (final entry in manualEntries) {
      if (seenIds.add(canonicalIdOf(entry))) {
        result.add(entry);
      }
    }
    if (configFor(provider).autoFetch) {
      for (final entry in fetchedEntries) {
        if (seenIds.add(canonicalIdOf(entry))) {
          result.add(entry);
        }
      }
    }
    return result;
  }
}
