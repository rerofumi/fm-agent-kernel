import 'package:agent_kernel/agent_kernel.dart';

/// Handles `sys_mem_pagein(mediaId: ...)` image re-projection into Segment 2
/// with profile, own-session history membership, per-step limit, and blob
/// existence checks ([D-1702], [D-1711], [D-1911]).
abstract final class MemPageinMediaHandler {
  static Future<SyscallResult<Map<String, dynamic>>> handleMediaPagein({
    required SyscallExecutionContext execContext,
    required String mediaId,
    required DirtySwapBackend? dirtySwapBackend,
    required MediaBlobStore? mediaBlobStore,
    required String Function()? contextIdProvider,
  }) async {
    // 1. Profile & store boundary check (WebResearcher is strictly denied media access; [D-1702], [D-1711]).
    if (execContext.pcb.profile == ProcessProfileId.webResearcher) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MEDIA_ACCESS_DENIED',
          message:
              'WebResearcher processes are not permitted to access media blobs.',
          recoverable: false,
        ),
      );
    }
    if (mediaBlobStore == null) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'MEDIA_BLOB_STORE_UNAVAILABLE',
          message: 'MediaBlobStore is not configured for sys_mem_pagein.',
          recoverable: false,
        ),
      );
    }

    // 2. Own-context history membership authorization (never probe MediaBlobStore before verifying membership).
    final memory = execContext.pcb.memory;
    ImageAttachmentRef? matchedRef;
    for (final turn in memory.historySegment.turns) {
      if (turn is CanonicalUserTurn) {
        for (final img in turn.images) {
          if (img.mediaId == mediaId) {
            matchedRef = img;
            break;
          }
        }
      }
      if (matchedRef != null) {
        break;
      }
    }

    if (matchedRef == null && dirtySwapBackend != null) {
      final candidatePids = <int>{execContext.pcb.pid};
      for (final page in memory.pageTable.pages) {
        final swapMeta = page.swapMeta;
        if (swapMeta != null) {
          candidatePids.add(swapMeta.pid);
        }
      }
      for (final pid in candidatePids) {
        final readRes = await dirtySwapBackend.readSwappedPages(
          sessionId: execContext.context.sessionId,
          pid: pid,
          pcb: pid == execContext.pcb.pid ? execContext.pcb : null,
        );
        if (!readRes.ok || readRes.value == null) {
          continue;
        }
        for (final record in readRes.value!) {
          for (final img in record.images) {
            if (img.mediaId == mediaId) {
              matchedRef = img;
              break;
            }
          }
          if (matchedRef != null) {
            break;
          }
        }
        if (matchedRef != null) {
          break;
        }
      }
    }

    if (matchedRef == null) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'MEDIA_NOT_IN_CONTEXT_HISTORY',
          message:
              'Media "$mediaId" does not exist in this session\'s conversation history.',
          recoverable: true,
        ),
      );
    }

    // 3. Per-step projection limit check (max 4 images; duplicate mediaId is idempotent).
    final ephemeral = memory.ephemeralSegment;
    final alreadyScheduled =
        ephemeral.pagedInImages.any((img) => img.mediaId == mediaId);
    if (!alreadyScheduled) {
      final active = ephemeral.activeProjectedImages;
      final alreadyActive = active.any((img) => img.mediaId == mediaId);
      if (!alreadyActive &&
          active.length >= EphemeralTailSegment.maxProjectedImagesPerStep) {
        return const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.edquot,
            reason: 'STEP_IMAGE_LIMIT_EXCEEDED',
            message: 'At most 4 images can be projected in a single LLM step.',
            recoverable: true,
          ),
        );
      }
    }

    // 4. Verify backing blob still exists on disk and passes symlink/boundary checks.
    final providedContextId = contextIdProvider?.call().trim();
    final effectiveContextId =
        (providedContextId != null && providedContextId.isNotEmpty)
            ? providedContextId
            : 'session:${execContext.context.sessionId}';

    final existsRes = await mediaBlobStore.existsBlob(
      contextId: effectiveContextId,
      sha256: matchedRef.sha256,
      mimeType: matchedRef.mimeType,
    );
    if (!existsRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(existsRes.error!);
    }
    if (existsRes.value != true) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'MEDIA_BLOB_NOT_FOUND',
          message:
              'Backing image blob for "$mediaId" is no longer available on disk.',
          recoverable: true,
        ),
      );
    }

    // 5. Enqueue for next 1 LLM step Segment 2 projection and return base64-free metadata confirmation.
    final enqueueRes = ephemeral.enqueuePagedInImage(matchedRef);
    if (!enqueueRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(enqueueRes.error!);
    }

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'mediaId': matchedRef.mediaId,
      'source': 'media_blob',
      'mimeType': matchedRef.mimeType,
      'width': matchedRef.width,
      'height': matchedRef.height,
      'byteLength': matchedRef.byteLength,
      'sha256': matchedRef.sha256,
      if (matchedRef.exifOrientation != null)
        'exifOrientation': matchedRef.exifOrientation,
      'projectedForNextStep': true,
      'notice':
          'Image ${matchedRef.mediaId} is scheduled for visual projection in Segment 2 on the next LLM step only and will auto-clear immediately afterwards.',
    });
  }
}
