import 'package:agent_kernel/agent_kernel.dart';

import 'llm_router.dart';
import 'model_catalog_service.dart';
import 'ollama_driver.dart';
import 'ollama_metadata_client.dart';

/// Stage 1 preflight vision capability resolver ([D-1712]).
///
/// Resolution precedence:
/// 1. Cached [ModelCatalogService.cachedSupportsVision] (`0` HTTP).
/// 2. For `local-ollama` / `ollama-cloud`, [OllamaDriver.resolveVisionCapability]
///    (or [OllamaMetadataClient.resolveVisionCapability]), reusing the 10-minute
///    `showPayload['capabilities']` cache without consulting `thinkingNegativeUntilUtc`.
/// 3. Offline static model-family table ([resolveStaticFamily]).
class VisionCapabilityResolver {
  const VisionCapabilityResolver({
    this.modelCatalogService,
    this.router,
    this.ollamaMetadataClient,
  });

  final ModelCatalogService? modelCatalogService;
  final LlmRouter? router;
  final OllamaMetadataClient? ollamaMetadataClient;

  /// Resolves [VisionCapability] for [model] before dispatching an image-bearing request.
  Future<VisionCapability> resolve(
    ModelIdentifier model, {
    CancellationToken? cancelToken,
  }) async {
    // Priority 1: Cached ModelCatalogService metadata (0 HTTP).
    final catalogSupports = modelCatalogService?.cachedSupportsVision(model);
    if (catalogSupports != null) {
      return catalogSupports
          ? VisionCapability.supported
          : VisionCapability.unsupported;
    }

    // Priority 2: Ollama `/api/show` capabilities (0 HTTP on warm 10m cache).
    if (model.provider == LlmProviderId.localOllama ||
        model.provider == LlmProviderId.ollamaCloud) {
      final driver = router?.driverFor(model.provider);
      if (driver is OllamaDriver) {
        final resolved = await driver.resolveVisionCapability(
          model.modelName,
          cancelToken: cancelToken,
        );
        if (resolved != VisionCapability.unknown) {
          return resolved;
        }
      } else if (ollamaMetadataClient != null) {
        final defaultRoot = Uri.parse(
          model.provider == LlmProviderId.ollamaCloud
              ? OllamaDriver.defaultCloudBaseUrl
              : OllamaDriver.defaultLocalBaseUrl,
        );
        final resolved = await ollamaMetadataClient!.resolveVisionCapability(
          defaultRoot,
          model.modelName,
          cancelToken: cancelToken,
        );
        if (resolved != VisionCapability.unknown) {
          return resolved;
        }
      }
    }

    // Priority 3: Offline static family heuristics.
    return resolveStaticFamily(model);
  }

  /// Offline static model-family vision capability heuristic ([D-1712] §2.1 #3).
  static VisionCapability resolveStaticFamily(ModelIdentifier model) {
    final lower = model.modelName.trim().toLowerCase();
    switch (model.provider) {
      case LlmProviderId.openai:
        if (lower.startsWith('o1-mini') ||
            lower.startsWith('o1-preview') ||
            lower.startsWith('o3-mini') ||
            lower.startsWith('gpt-3.5') ||
            lower.startsWith('babbage') ||
            lower.startsWith('davinci') ||
            lower.contains('-tts') ||
            lower.contains('-audio') ||
            lower.contains('-realtime') ||
            lower.contains('-transcribe') ||
            lower.contains('embed')) {
          return VisionCapability.unsupported;
        }
        if (lower.startsWith('gpt-4o') ||
            lower.startsWith('gpt-4.1') ||
            lower.startsWith('gpt-4.5') ||
            lower.startsWith('gpt-5') ||
            lower.startsWith('gpt-6') ||
            lower == 'o1' ||
            lower.startsWith('o1-') ||
            lower == 'o3' ||
            lower.startsWith('o3-') ||
            lower.startsWith('o4-mini')) {
          return VisionCapability.supported;
        }
        return VisionCapability.unknown;

      case LlmProviderId.gemini:
        final clean = lower.startsWith('models/')
            ? lower.substring('models/'.length)
            : lower;
        if (clean.contains('-tts') ||
            clean.startsWith('lyria-') ||
            clean.startsWith('text-embedding-') ||
            clean.startsWith('embedding-') ||
            clean == 'aqa') {
          return VisionCapability.unsupported;
        }
        if (clean.startsWith('gemini-1.5-') ||
            clean.startsWith('gemini-2.') ||
            clean.startsWith('gemini-3') ||
            clean.startsWith('gemini-4')) {
          return VisionCapability.supported;
        }
        return VisionCapability.unknown;

      case LlmProviderId.openRouter:
      case LlmProviderId.nousPortal:
      case LlmProviderId.openaiCompat:
      case LlmProviderId.localOllama:
      case LlmProviderId.ollamaCloud:
        if (lower.contains('embed')) {
          return VisionCapability.unsupported;
        }
        return VisionCapability.unknown;
    }
  }
}
