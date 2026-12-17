import 'package:agent_kernel/agent_kernel.dart';

import 'llm_router.dart';
import 'model_catalog_service.dart';
import 'model_family_catalog.dart';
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

  /// Offline static model-family vision capability heuristic ([D-1712] §2.1 #3, [D-1907]).
  static VisionCapability resolveStaticFamily(ModelIdentifier model) {
    final supported = ModelFamilyCatalog.lookupStaticVisionCapability(
      model.provider,
      model.modelName,
    );
    if (supported == true) {
      return VisionCapability.supported;
    }
    if (supported == false) {
      return VisionCapability.unsupported;
    }
    return VisionCapability.unknown;
  }
}
