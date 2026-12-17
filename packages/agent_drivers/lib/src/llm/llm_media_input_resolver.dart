import 'dart:typed_data';

import 'package:agent_kernel/agent_kernel.dart';

import 'vision_capability_resolver.dart';

/// Outcome of Stage 1 vision preflight check ([D-1712], [D-1909]).
final class VisionPreflightResult {
  const VisionPreflightResult({
    required this.capability,
    this.error,
    this.shouldEmitAudit = false,
  });

  final VisionCapability capability;
  final SyscallError? error;
  final bool shouldEmitAudit;

  bool get ok => error == null;
}

/// Resolves vision preflight capability and in-memory image media blobs for `sys_llm_chat` ([D-1705], [D-1712], [D-1909]).
class LlmMediaInputResolver {
  const LlmMediaInputResolver({
    required this.visionCapabilityResolver,
    this.mediaBlobStore,
    this.contextIdProvider,
  });

  final VisionCapabilityResolver visionCapabilityResolver;
  final MediaBlobStore? mediaBlobStore;
  final String Function()? contextIdProvider;

  /// Stage 1 preflight vision capability check before paging/eviction or HTTP ([D-1712]).
  Future<VisionPreflightResult> checkVisionPreflight({
    required ModelIdentifier model,
    required List<ImageAttachmentRef> activeStepImages,
    CancellationToken? cancelToken,
  }) async {
    if (activeStepImages.isEmpty) {
      return const VisionPreflightResult(capability: VisionCapability.unknown);
    }
    final VisionCapability preflightVisionCapability;
    try {
      preflightVisionCapability = await visionCapabilityResolver.resolve(
        model,
        cancelToken: cancelToken,
      );
    } on LlmDriverException catch (e) {
      return VisionPreflightResult(
        capability: VisionCapability.unknown,
        error: e.error,
        shouldEmitAudit: false,
      );
    }
    if (preflightVisionCapability == VisionCapability.unsupported) {
      return VisionPreflightResult(
        capability: preflightVisionCapability,
        error: SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'VISION_NOT_SUPPORTED',
          message:
              'Model "${model.canonicalId}" does not support image (vision) input.',
          recoverable: false,
        ),
        shouldEmitAudit: true,
      );
    }
    return VisionPreflightResult(capability: preflightVisionCapability);
  }

  /// Resolves projected image blobs strictly in memory immediately before dispatch ([D-1705]).
  Future<SyscallResult<Map<String, Uint8List>>> resolveMediaBlobs({
    required ProcessControlBlock pcb,
    required String sessionId,
    required List<ImageAttachmentRef> projectedImages,
  }) async {
    if (projectedImages.isEmpty) {
      return const SyscallResult<Map<String, Uint8List>>.success(
        <String, Uint8List>{},
      );
    }
    if (pcb.profile == ProcessProfileId.webResearcher) {
      return const SyscallResult<Map<String, Uint8List>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MEDIA_ACCESS_DENIED',
          message:
              'WebResearcher process is not permitted to access image blobs.',
          recoverable: false,
        ),
      );
    }
    if (mediaBlobStore == null) {
      return const SyscallResult<Map<String, Uint8List>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MEDIA_BLOB_STORE_UNAVAILABLE',
          message:
              'MediaBlobStore is not configured for image input resolution.',
          recoverable: false,
        ),
      );
    }
    final contextId = contextIdProvider?.call() ?? 'session:$sessionId';
    final resolvedMap = <String, Uint8List>{};
    for (final ref in projectedImages) {
      if (resolvedMap.containsKey(ref.mediaId)) {
        continue;
      }
      final readRes = await mediaBlobStore!.readBlob(
        contextId: contextId,
        sha256: ref.sha256,
        mimeType: ref.mimeType,
      );
      if (!readRes.ok) {
        return SyscallResult<Map<String, Uint8List>>.failure(readRes.error!);
      }
      resolvedMap[ref.mediaId] = readRes.value!;
    }
    return SyscallResult<Map<String, Uint8List>>.success(resolvedMap);
  }

  /// Collects all [ImageAttachmentRef] entries referenced by [prompt].
  static List<ImageAttachmentRef> collectProjectedImages(
    ProjectedPrompt prompt,
  ) {
    final images = <ImageAttachmentRef>[];
    for (final msg in prompt.messages) {
      if (msg.images.isNotEmpty) {
        images.addAll(msg.images);
      }
    }
    return images;
  }

  /// Builds audit debug metadata for image attachments.
  static Map<String, dynamic> buildImageMetaDebug(
    List<ImageAttachmentRef> images,
  ) {
    var totalBytes = 0;
    final mediaIds = <String>[];
    for (final img in images) {
      totalBytes += img.byteLength;
      mediaIds.add(img.mediaId);
    }
    return <String, dynamic>{
      'imageCount': images.length,
      'imageTotalBytes': totalBytes,
      'mediaIds': mediaIds,
    };
  }
}
