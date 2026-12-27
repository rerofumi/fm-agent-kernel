import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';

/// Assembled LLM runtime bundle sharing environment, policy, 7-provider router,
/// context window resolver, and a single [OllamaMetadataClient] ([D-1301], [D-1305]).
class LlmRuntimeBundle {
  const LlmRuntimeBundle({
    required this.envLoader,
    required this.modelPolicy,
    required this.router,
    required this.contextWindowResolver,
    required this.ollamaMetadataClient,
    required this.ownedDrivers,
    this.modelPolicySourcePath,
    bool ownsWindowResolver = false,
    bool ownsMetadataClient = false,
  })  : _ownsWindowResolver = ownsWindowResolver,
        _ownsMetadataClient = ownsMetadataClient;

  final LlmEnvLoader envLoader;
  final ModelPolicy modelPolicy;
  final String? modelPolicySourcePath;
  final LlmRouter router;
  final ContextWindowSource contextWindowResolver;
  final OllamaMetadataClient ollamaMetadataClient;
  final List<LlmDriver> ownedDrivers;

  final bool _ownsWindowResolver;
  final bool _ownsMetadataClient;

  /// Best-effort releases owned drivers (including Gemini explicit caches),
  /// owned [ContextWindowResolver], and owned [OllamaMetadataClient].
  Future<void> dispose() async {
    for (final driver in ownedDrivers) {
      try {
        if (driver is GeminiDriver) {
          await driver.dispose();
        } else if (driver is OllamaDriver) {
          driver.close();
        } else if (driver is OpenAiCompatDriver) {
          driver.close();
        } else if (driver is OpenAiDriver) {
          driver.close();
        }
      } catch (_) {
        // Best-effort resource cleanup on shutdown.
      }
    }
    if (_ownsWindowResolver && contextWindowResolver is ContextWindowResolver) {
      try {
        (contextWindowResolver as ContextWindowResolver).close();
      } catch (_) {
        // Best-effort cleanup.
      }
    }
    if (_ownsMetadataClient) {
      try {
        ollamaMetadataClient.close();
      } catch (_) {
        // Best-effort cleanup.
      }
    }
  }
}

/// Single factory building the 7-provider [LlmRouter], [ModelPolicy], [ContextWindowSource],
/// and shared [OllamaMetadataClient] for both [KernelBootstrap] and [RetrospectiveRunner]
/// ([D-1301], [D-1305]).
final class LlmRuntimeFactory {
  const LlmRuntimeFactory._();

  /// Constructs a consistent [LlmRuntimeBundle] eliminating baseUrl / keepAlive /
  /// `/api/show` metadata cache drift across runtime entrypoints.
  static LlmRuntimeBundle build({
    required String workspaceHostRoot,
    String? agentHomeDir,
    String? fallbackConfigDir,
    SecretRedactor? redactor,
    LlmEnvLoader? envLoader,
    ModelPolicy? modelPolicy,
    LlmRouter? llmRouter,
    Map<LlmProviderId, LlmDriver>? llmDrivers,
    ContextWindowSource? contextWindowSource,
    ContextWindowConfig contextWindowConfig = const ContextWindowConfig(),
    OllamaMetadataClient? ollamaMetadataClient,
    ProviderExecutionQueue? executionQueue,
    String? localOllamaBaseUrl,
    String? ollamaCloudBaseUrl,
    String? openRouterBaseUrl,
    String? openAiBaseUrl,
    String? geminiBaseUrl,
    String? nousPortalBaseUrl,
    String? openCodeGoBaseUrl,
    String? openAiCompatBaseUrl,
    Map<String, String> providerBaseUrls = const <String, String>{},
    String keepAlive = '15m',
    Duration requestTimeout = const Duration(seconds: 120),
    DateTime Function()? clock,
  }) {
    final effectiveRedactor =
        redactor ?? envLoader?.redactor ?? SecretRedactor();
    final effectiveEnvLoader = envLoader ??
        LlmEnvLoader(
          sessionCwd: workspaceHostRoot,
          agentHomeDir: agentHomeDir,
          fallbackConfigDir: fallbackConfigDir,
          redactor: effectiveRedactor,
        );

    final ModelsConfigLoadResult? loadedModelsConfig = modelPolicy == null
        ? ModelsConfigLoader(
            sessionCwd: workspaceHostRoot,
            agentHomeDir: agentHomeDir,
            fallbackConfigDir: fallbackConfigDir,
          ).load()
        : null;
    final effectiveModelPolicy = modelPolicy ??
        ModelPolicy(
          config: loadedModelsConfig!.config,
          envLoader: effectiveEnvLoader,
          explicitOpenAiCompatBaseUrl: openAiCompatBaseUrl,
          providerBaseUrls: providerBaseUrls,
        );
    final modelPolicySourcePath = loadedModelsConfig?.sourcePath;
    final baseUrlOverrides = ProviderBaseUrlOverrides(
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
    final resolvedOpenAiCompatBaseUrl =
        baseUrlOverrides.forProvider(LlmProviderId.openaiCompat) ??
            effectiveModelPolicy.resolveOpenAiCompatBaseUrl();

    final ownsMetadataClient = ollamaMetadataClient == null;
    final effectiveMetadataClient = ollamaMetadataClient ??
        OllamaMetadataClient(
          redactor: effectiveRedactor,
          clock: clock,
        );

    final ownedDrivers = <LlmDriver>[];
    final LlmRouter effectiveRouter;
    if (llmRouter != null) {
      effectiveRouter = llmRouter;
    } else {
      final drivers = <LlmProviderId, LlmDriver>{};

      void registerDriver(
        LlmProviderId id,
        LlmDriver Function() buildDefault,
      ) {
        final injected = llmDrivers?[id];
        if (injected != null) {
          drivers[id] = injected;
          return;
        }
        final created = buildDefault();
        drivers[id] = created;
        ownedDrivers.add(created);
      }

      registerDriver(
        LlmProviderId.localOllama,
        () => OllamaDriver.local(
          baseUrl: baseUrlOverrides.forProvider(LlmProviderId.localOllama),
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          metadataClient: effectiveMetadataClient,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
          clock: clock,
        ),
      );
      registerDriver(
        LlmProviderId.ollamaCloud,
        () => OllamaDriver.cloud(
          baseUrl: baseUrlOverrides.forProvider(LlmProviderId.ollamaCloud),
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          metadataClient: effectiveMetadataClient,
          keepAlive: keepAlive,
          requestTimeout: requestTimeout,
          clock: clock,
        ),
      );
      registerDriver(
        LlmProviderId.openRouter,
        () => OpenRouterDriver(
          baseUrl: baseUrlOverrides.forProvider(LlmProviderId.openRouter),
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: requestTimeout,
        ),
      );
      registerDriver(
        LlmProviderId.openai,
        () => OpenAiDriver(
          baseUrl: baseUrlOverrides.forProvider(LlmProviderId.openai),
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: requestTimeout,
        ),
      );
      registerDriver(
        LlmProviderId.gemini,
        () => GeminiDriver(
          baseUrl: baseUrlOverrides.forProvider(LlmProviderId.gemini),
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: requestTimeout,
        ),
      );
      registerDriver(
        LlmProviderId.nousPortal,
        () => NousPortalDriver(
          baseUrl: baseUrlOverrides.forProvider(LlmProviderId.nousPortal),
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: requestTimeout,
        ),
      );
      registerDriver(
        LlmProviderId.opencodeGo,
        () => OpenCodeGoDriver(
          baseUrl: baseUrlOverrides.forProvider(LlmProviderId.opencodeGo),
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: requestTimeout,
        ),
      );
      registerDriver(
        LlmProviderId.openaiCompat,
        () => LocalOpenAiCompatDriver(
          baseUrl: resolvedOpenAiCompatBaseUrl,
          envLoader: effectiveEnvLoader,
          redactor: effectiveRedactor,
          requestTimeout: requestTimeout,
        ),
      );

      for (final cfg in effectiveModelPolicy.config.dynamicProviders) {
        final preset = OpenAiCompatProviderPreset.forDynamicProvider(cfg);
        registerDriver(
          cfg.provider,
          () => PresetOpenAiCompatDriver(
            preset: preset,
            baseUrl: baseUrlOverrides.forProvider(cfg.provider) ??
                effectiveModelPolicy.resolveProviderBaseUrl(cfg.provider) ??
                cfg.baseUrl,
            envLoader: effectiveEnvLoader,
            redactor: effectiveRedactor,
            requestTimeout: requestTimeout,
          ),
        );
      }

      effectiveRouter = LlmRouter(
        drivers: drivers,
        executionQueue: executionQueue,
      );
    }

    final bool ownsWindowResolver;
    final ContextWindowSource effectiveWindowSource;
    if (contextWindowSource != null) {
      effectiveWindowSource = contextWindowSource;
      ownsWindowResolver = false;
    } else {
      effectiveWindowSource = ContextWindowResolver(
        config: contextWindowConfig,
        localOllamaBaseUrl: localOllamaBaseUrl,
        ollamaCloudBaseUrl: ollamaCloudBaseUrl,
        openRouterBaseUrl: openRouterBaseUrl,
        openAiBaseUrl: openAiBaseUrl,
        geminiBaseUrl: geminiBaseUrl,
        nousPortalBaseUrl: nousPortalBaseUrl,
        openCodeGoBaseUrl: openCodeGoBaseUrl,
        openAiCompatBaseUrl: resolvedOpenAiCompatBaseUrl,
        providerBaseUrls: providerBaseUrls,
        modelsConfig: effectiveModelPolicy.config,
        envLoader: effectiveEnvLoader,
        redactor: effectiveRedactor,
        ollamaMetadataClient: effectiveMetadataClient,
        clock: clock,
      );
      ownsWindowResolver = true;
    }

    return LlmRuntimeBundle(
      envLoader: effectiveEnvLoader,
      modelPolicy: effectiveModelPolicy,
      modelPolicySourcePath: modelPolicySourcePath,
      router: effectiveRouter,
      contextWindowResolver: effectiveWindowSource,
      ollamaMetadataClient: effectiveMetadataClient,
      ownedDrivers: List<LlmDriver>.unmodifiable(ownedDrivers),
      ownsWindowResolver: ownsWindowResolver,
      ownsMetadataClient: ownsMetadataClient,
    );
  }
}
