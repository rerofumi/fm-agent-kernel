import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show ServiceCommandBindingContext;

import 'own_session_io_spill_reader.dart';

/// Resolved input bundle for `decision.evaluate` ready for driver transmission ([D-3007], [D-3008]).
final class ResolvedEvaluateInput {
  const ResolvedEvaluateInput({
    required this.targetMetadata,
    this.stateText,
    this.stateJson,
    this.images = const <DecisionImageInput>[],
  });

  final Map<String, dynamic> targetMetadata;
  final String? stateText;
  final Object? stateJson;
  final List<DecisionImageInput> images;
}

/// Single candidate item resolved for `decision.rank` ([D-3007], [D-3008]).
final class ResolvedRankCandidate {
  const ResolvedRankCandidate({
    required this.inputIndex,
    required this.sortKey,
    this.startLine,
    this.endLine,
    required this.resultMetadata,
    this.textContent,
    this.textByteLength = 0,
    this.imageInput,
  });

  final int inputIndex;
  final String sortKey;
  final int? startLine;
  final int? endLine;

  /// Pure metadata included in the rank output entry (ZERO raw text / excerpts).
  final Map<String, dynamic> resultMetadata;

  final String? textContent;
  final int textByteLength;
  final DecisionImageInput? imageInput;

  bool get isImage => imageInput != null;
}

/// Resolved candidate set for `decision.rank` ([D-3007], [D-3008]).
final class ResolvedRankCandidates {
  const ResolvedRankCandidates({
    required this.kind,
    required this.candidates,
    this.skippedBinaryOrNonUtf8 = 0,
    this.skippedOversized = 0,
  });

  final String kind;
  final List<ResolvedRankCandidate> candidates;
  final int skippedBinaryOrNonUtf8;
  final int skippedOversized;

  int get skippedCount => skippedBinaryOrNonUtf8 + skippedOversized;
}

/// Fail-Closed resolver enforcing VFS Path ACL, own-session `io_spill`,
/// `jj diff` lock + `deniedSubpaths` hunk filtering, on-memory VFS image EXIF
/// stripping, and own-session `mediaId` membership before any HTTP call ([D-3008]).
final class DecisionTargetResolver {
  const DecisionTargetResolver._();

  static const int maxSingleVfsFileBytes = 128 * 1024; // 128 KiB
  static const int maxMultiVfsFilesTotalBytes = 256 * 1024; // 256 KiB
  static const int maxEvaluateVfsFilesCount = 16;
  static const int maxIoSpillEvaluateBytes = 256 * 1024; // 256 KiB
  static const int maxIoSpillRankBytes = 2 * 1024 * 1024; // 2 MiB
  static const int maxJjDiffBytes = 256 * 1024; // 256 KiB
  static const int maxJjDiffPathsCount = 32;
  static const int maxInlineBytes = 64 * 1024; // 64 KiB
  static const int maxLineRangeSourceFileBytes = 2 * 1024 * 1024; // 2 MiB pre-slice guard

  static const int maxImagesPerEvaluate = 4;
  static const int maxSingleImageBytesDefault = 5 * 1024 * 1024; // 5 MiB
  static const int maxSingleImageBytesOllamaCloud = 4 * 1024 * 1024; // 4 MiB
  static const int maxTotalImagesBytes = 12 * 1024 * 1024; // 12 MiB

  static const int maxRankCandidates = 64;
  static const int defaultRankGlobMaxCandidates = 32;
  static const int maxRankImageCandidates = 16;
  static const int minSpillLinesPerChunk = 20;
  static const int maxSpillLinesPerChunk = 1000;
  static const int defaultSpillLinesPerChunk = 200;

  static int perImageByteLimit(LlmProviderId provider) =>
      provider == LlmProviderId.ollamaCloud
          ? maxSingleImageBytesOllamaCloud
          : maxSingleImageBytesDefault;

  /// Resolves `evaluate` `target` and optional `images` Fail-Closed before HTTP transmission.
  static Future<SyscallResult<ResolvedEvaluateInput>> resolveEvaluateInput({
    required ServiceCommandBindingContext sessionContext,
    required SyscallExecutionContext execContext,
    required Map<String, dynamic> target,
    List<dynamic>? rawImages,
    required LlmProviderId provider,
  }) async {
    final kind = target['kind'];
    if (kind is! String || kind.trim().isEmpty) {
      return const SyscallResult<ResolvedEvaluateInput>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_TARGET_KIND',
          message: 'target.kind must be a non-empty string.',
          recoverable: false,
        ),
      );
    }

    final perImageLimit = perImageByteLimit(provider);
    final images = <DecisionImageInput>[];
    var totalImageBytes = 0;

    String? stateText;
    Object? stateJson;
    Map<String, dynamic> targetMeta;

    switch (kind) {
      case 'vfs_file':
        final err = _checkAllowedKeys(
          target,
          const <String>{'kind', 'path', 'startLine', 'endLine'},
          contextLabel: 'target(vfs_file)',
        );
        if (err != null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(err);
        }
        final rawPath = target['path'];
        if (rawPath is! String || rawPath.trim().isEmpty) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PATH',
              message: 'target.path must be a non-empty string.',
              recoverable: false,
            ),
          );
        }
        final lineRangeRes = _parseOptionalLineRange(
          target['startLine'],
          target['endLine'],
        );
        if (!lineRangeRes.ok) {
          return SyscallResult<ResolvedEvaluateInput>.failure(
            lineRangeRes.error!,
          );
        }
        final range = lineRangeRes.value!;
        final readRes = _readVfsTextFile(
          namespace: execContext.pcb.namespace,
          cspace: execContext.pcb.cspace,
          rawPath: rawPath,
          maxBytes: maxSingleVfsFileBytes,
          startLine: range.startLine,
          endLine: range.endLine,
        );
        if (!readRes.ok || readRes.value == null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(readRes.error!);
        }
        final file = readRes.value!;
        stateText = file.text;
        targetMeta = <String, dynamic>{
          'kind': 'vfs_file',
          'path': file.virtualPath,
          if (file.startLine != null) 'startLine': file.startLine,
          if (file.endLine != null) 'endLine': file.endLine,
          'byteLength': file.byteLength,
        };

      case 'vfs_files':
        final err = _checkAllowedKeys(
          target,
          const <String>{'kind', 'paths'},
          contextLabel: 'target(vfs_files)',
        );
        if (err != null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(err);
        }
        final rawPaths = target['paths'];
        if (rawPaths is! List ||
            rawPaths.isEmpty ||
            rawPaths.length > maxEvaluateVfsFilesCount) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PATHS',
              message:
                  'target.paths must be an array of 1..$maxEvaluateVfsFilesCount file paths.',
              recoverable: false,
            ),
          );
        }
        final filesMap = <String, String>{};
        final resolvedPaths = <String>[];
        var totalBytes = 0;
        for (final item in rawPaths) {
          if (item is! String || item.trim().isEmpty) {
            return const SyscallResult<ResolvedEvaluateInput>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_PATH',
                message: 'Each entry in target.paths must be a non-empty string.',
                recoverable: false,
              ),
            );
          }
          final readRes = _readVfsTextFile(
            namespace: execContext.pcb.namespace,
            cspace: execContext.pcb.cspace,
            rawPath: item,
            maxBytes: maxSingleVfsFileBytes,
          );
          if (!readRes.ok || readRes.value == null) {
            return SyscallResult<ResolvedEvaluateInput>.failure(readRes.error!);
          }
          final file = readRes.value!;
          totalBytes += file.byteLength;
          if (totalBytes > maxMultiVfsFilesTotalBytes) {
            return const SyscallResult<ResolvedEvaluateInput>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'PAYLOAD_TOO_LARGE',
                message:
                    'Combined size of target.paths exceeds 256 KiB UTF-8 limit.',
                recoverable: false,
              ),
            );
          }
          resolvedPaths.add(file.virtualPath);
          filesMap[file.virtualPath] = file.text;
        }
        stateJson = <String, dynamic>{'files': filesMap};
        targetMeta = <String, dynamic>{
          'kind': 'vfs_files',
          'paths': resolvedPaths,
          'fileCount': resolvedPaths.length,
          'byteLength': totalBytes,
        };

      case 'io_spill':
        final err = _checkAllowedKeys(
          target,
          const <String>{'kind', 'path', 'startLine', 'endLine'},
          contextLabel: 'target(io_spill)',
        );
        if (err != null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(err);
        }
        final rawPath = target['path'];
        if (rawPath is! String || rawPath.trim().isEmpty) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PATH',
              message: 'target.path must be a non-empty string.',
              recoverable: false,
            ),
          );
        }
        final lineRangeRes = _parseOptionalLineRange(
          target['startLine'],
          target['endLine'],
        );
        if (!lineRangeRes.ok) {
          return SyscallResult<ResolvedEvaluateInput>.failure(
            lineRangeRes.error!,
          );
        }
        final range = lineRangeRes.value!;
        final maxReadBytes = (range.startLine != null || range.endLine != null)
            ? maxIoSpillRankBytes
            : maxIoSpillEvaluateBytes;
        final spillRes = OwnSessionIoSpillReader.readOwnSpillFile(
          sessionContext: sessionContext,
          execContext: execContext,
          rawVirtualPath: rawPath,
          maxBytes: maxReadBytes,
        );
        if (!spillRes.ok || spillRes.value == null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(spillRes.error!);
        }
        final spill = spillRes.value!;
        final sliced = _applyOptionalLineSlice(
          spill.text,
          startLine: range.startLine,
          endLine: range.endLine,
          maxBytes: maxIoSpillEvaluateBytes,
        );
        if (!sliced.ok || sliced.value == null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(sliced.error!);
        }
        stateText = sliced.value!.text;
        targetMeta = <String, dynamic>{
          'kind': 'io_spill',
          'path': spill.virtualPath,
          if (sliced.value!.startLine != null)
            'startLine': sliced.value!.startLine,
          if (sliced.value!.endLine != null) 'endLine': sliced.value!.endLine,
          'byteLength': sliced.value!.byteLength,
        };

      case 'jj_diff':
        final err = _checkAllowedKeys(
          target,
          const <String>{'kind', 'paths'},
          contextLabel: 'target(jj_diff)',
        );
        if (err != null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(err);
        }
        final diffRes = await _resolveJjDiff(
          sessionContext: sessionContext,
          execContext: execContext,
          rawPaths: target['paths'],
        );
        if (!diffRes.ok || diffRes.value == null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(diffRes.error!);
        }
        stateText = diffRes.value!.diffText;
        targetMeta = <String, dynamic>{
          'kind': 'jj_diff',
          if (diffRes.value!.validatedPaths != null)
            'paths': diffRes.value!.validatedPaths,
          'byteLength': diffRes.value!.byteLength,
        };

      case 'vfs_image':
        final err = _checkAllowedKeys(
          target,
          const <String>{'kind', 'path'},
          contextLabel: 'target(vfs_image)',
        );
        if (err != null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(err);
        }
        final rawPath = target['path'];
        if (rawPath is! String || rawPath.trim().isEmpty) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PATH',
              message: 'target.path must be a non-empty string.',
              recoverable: false,
            ),
          );
        }
        final imgRes = _resolveVfsImage(
          namespace: execContext.pcb.namespace,
          cspace: execContext.pcb.cspace,
          rawPath: rawPath,
          perImageLimit: perImageLimit,
        );
        if (!imgRes.ok || imgRes.value == null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(imgRes.error!);
        }
        final img = imgRes.value!;
        images.add(img.input);
        totalImageBytes += img.input.bytes.length;
        targetMeta = <String, dynamic>{
          'kind': 'vfs_image',
          'path': img.virtualPath,
          'mimeType': img.input.mimeType,
          'width': img.width,
          'height': img.height,
          'byteLength': img.input.bytes.length,
        };

      case 'media':
        final err = _checkAllowedKeys(
          target,
          const <String>{'kind', 'mediaId'},
          contextLabel: 'target(media)',
        );
        if (err != null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(err);
        }
        final rawMediaId = target['mediaId'];
        if (rawMediaId is! String || rawMediaId.trim().isEmpty) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_MEDIA_ID',
              message: 'target.mediaId must be a non-empty string.',
              recoverable: false,
            ),
          );
        }
        final mediaRes = await _resolveMediaImage(
          sessionContext: sessionContext,
          execContext: execContext,
          mediaId: rawMediaId.trim(),
          perImageLimit: perImageLimit,
        );
        if (!mediaRes.ok || mediaRes.value == null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(mediaRes.error!);
        }
        final media = mediaRes.value!;
        images.add(media.input);
        totalImageBytes += media.input.bytes.length;
        targetMeta = <String, dynamic>{
          'kind': 'media',
          'mediaId': media.ref.mediaId,
          'mimeType': media.ref.mimeType,
          'width': media.ref.width,
          'height': media.ref.height,
          'byteLength': media.input.bytes.length,
        };

      case 'inline':
        final err = _checkAllowedKeys(
          target,
          const <String>{'kind', 'text', 'data'},
          contextLabel: 'target(inline)',
        );
        if (err != null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(err);
        }
        final hasText = target.containsKey('text') && target['text'] != null;
        final hasData = target.containsKey('data') && target['data'] != null;
        if (hasText == hasData) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_INLINE_TARGET',
              message:
                  'inline target must specify exactly one of "text" (string) or "data" (object).',
              recoverable: false,
            ),
          );
        }
        if (hasText) {
          final rawText = target['text'];
          if (rawText is! String) {
            return const SyscallResult<ResolvedEvaluateInput>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_INLINE_TARGET',
                message: 'inline target.text must be a string.',
                recoverable: false,
              ),
            );
          }
          final bytes = utf8.encode(rawText);
          if (bytes.length > maxInlineBytes) {
            return const SyscallResult<ResolvedEvaluateInput>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'PAYLOAD_TOO_LARGE',
                message: 'inline target.text exceeds 64 KiB UTF-8 limit.',
                recoverable: false,
              ),
            );
          }
          stateText = rawText;
          targetMeta = <String, dynamic>{
            'kind': 'inline',
            'byteLength': bytes.length,
          };
        } else {
          final rawData = target['data'];
          if (rawData is! Map) {
            return const SyscallResult<ResolvedEvaluateInput>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_INLINE_TARGET',
                message: 'inline target.data must be a JSON object.',
                recoverable: false,
              ),
            );
          }
          final String encoded;
          try {
            encoded = jsonEncode(rawData);
          } catch (e) {
            return SyscallResult<ResolvedEvaluateInput>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_INLINE_TARGET',
                message: 'inline target.data is not JSON-serializable: $e',
                recoverable: false,
              ),
            );
          }
          final bytes = utf8.encode(encoded);
          if (bytes.length > maxInlineBytes) {
            return const SyscallResult<ResolvedEvaluateInput>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'PAYLOAD_TOO_LARGE',
                message: 'inline target.data exceeds 64 KiB UTF-8 limit.',
                recoverable: false,
              ),
            );
          }
          stateJson = Map<String, dynamic>.from(rawData);
          targetMeta = <String, dynamic>{
            'kind': 'inline',
            'byteLength': bytes.length,
          };
        }

      default:
        return SyscallResult<ResolvedEvaluateInput>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_TARGET_KIND',
            message: 'Unsupported target.kind "$kind".',
            recoverable: false,
          ),
        );
    }

    // Resolve optional additional `images` references (combined max 4 images, <= 12 MiB).
    if (rawImages != null && rawImages.isNotEmpty) {
      if (images.length + rawImages.length > maxImagesPerEvaluate) {
        return const SyscallResult<ResolvedEvaluateInput>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'TOO_MANY_IMAGES',
            message:
                'Total images (including target image) cannot exceed $maxImagesPerEvaluate.',
            recoverable: false,
          ),
        );
      }
      for (final rawItem in rawImages) {
        if (rawItem is! Map) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_IMAGE_REF',
              message: 'Each entry in images must be an object.',
              recoverable: false,
            ),
          );
        }
        final item = Map<String, dynamic>.from(rawItem);
        final resolvedImg = await _resolveImageRef(
          sessionContext: sessionContext,
          execContext: execContext,
          item: item,
          perImageLimit: perImageLimit,
        );
        if (!resolvedImg.ok || resolvedImg.value == null) {
          return SyscallResult<ResolvedEvaluateInput>.failure(
            resolvedImg.error!,
          );
        }
        totalImageBytes += resolvedImg.value!.input.bytes.length;
        if (totalImageBytes > maxTotalImagesBytes) {
          return const SyscallResult<ResolvedEvaluateInput>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'IMAGE_SIZE_EXCEEDED',
              message: 'Combined image size exceeds 12 MiB limit.',
              recoverable: false,
            ),
          );
        }
        images.add(resolvedImg.value!.input);
      }
    }

    return SyscallResult<ResolvedEvaluateInput>.success(
      ResolvedEvaluateInput(
        targetMetadata: targetMeta,
        stateText: stateText,
        stateJson: stateJson,
        images: images,
      ),
    );
  }

  /// Resolves `rank` `candidates` Fail-Closed before HTTP transmission ([D-3007], [D-3008]).
  static Future<SyscallResult<ResolvedRankCandidates>> resolveRankCandidates({
    required ServiceCommandBindingContext sessionContext,
    required SyscallExecutionContext execContext,
    required Map<String, dynamic> candidatesObj,
    required LlmProviderId provider,
  }) async {
    final kind = candidatesObj['kind'];
    if (kind is! String || kind.trim().isEmpty) {
      return const SyscallResult<ResolvedRankCandidates>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_CANDIDATES_KIND',
          message: 'candidates.kind must be a non-empty string.',
          recoverable: false,
        ),
      );
    }

    switch (kind) {
      case 'vfs_glob':
        final err = _checkAllowedKeys(
          candidatesObj,
          const <String>{'kind', 'pattern', 'subpath', 'maxCandidates'},
          contextLabel: 'candidates(vfs_glob)',
        );
        if (err != null) {
          return SyscallResult<ResolvedRankCandidates>.failure(err);
        }
        final pattern = candidatesObj['pattern'];
        if (pattern is! String || pattern.trim().isEmpty) {
          return const SyscallResult<ResolvedRankCandidates>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_GLOB_PATTERN',
              message: 'candidates.pattern must be a non-empty string.',
              recoverable: false,
            ),
          );
        }
        var maxCandidates = defaultRankGlobMaxCandidates;
        final rawMax = candidatesObj['maxCandidates'];
        if (rawMax != null) {
          if (rawMax is! int || rawMax < 1 || rawMax > maxRankCandidates) {
            return const SyscallResult<ResolvedRankCandidates>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_MAX_CANDIDATES',
                message:
                    'candidates.maxCandidates must be an integer between 1 and $maxRankCandidates.',
                recoverable: false,
              ),
            );
          }
          maxCandidates = rawMax;
        }
        final rawSubpath = candidatesObj['subpath'];
        String effectiveSubpath = VfsNamespace.virtualRoot;
        if (rawSubpath != null) {
          if (rawSubpath is! String || rawSubpath.trim().isEmpty) {
            return const SyscallResult<ResolvedRankCandidates>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_SUBPATH',
                message: 'candidates.subpath must be a non-empty string.',
                recoverable: false,
              ),
            );
          }
          effectiveSubpath = rawSubpath.trim();
        }

        final ns = execContext.pcb.namespace;
        final patternErr = FsGlobMatcher.validatePatternSafety(
          pattern,
          namespace: ns,
          baseVirtualPath: effectiveSubpath,
        );
        if (patternErr != null) {
          return SyscallResult<ResolvedRankCandidates>.failure(
            _nonRecoverable(patternErr),
          );
        }

        final baseRes = ns.resolveVirtualPath(
          effectiveSubpath,
          allowRoot: true,
          checkProtected: true,
          checkSymlinks: true,
        );
        if (!baseRes.ok || baseRes.value == null) {
          return SyscallResult<ResolvedRankCandidates>.failure(
            _nonRecoverable(baseRes.error!),
          );
        }
        if (baseRes.value!.isSkillsMount) {
          final skillErr = FsSearchOps.checkSkillsReadAccess(
            resolved: baseRes.value!,
            effectiveNamespace: ns,
            cspace: execContext.pcb.cspace,
          );
          if (skillErr != null) {
            return SyscallResult<ResolvedRankCandidates>.failure(
              _nonRecoverable(skillErr),
            );
          }
        }

        final compiled = FsGlobMatcher.compileGlobPattern(pattern);
        if (!compiled.ok || compiled.value == null) {
          return SyscallResult<ResolvedRankCandidates>.failure(compiled.error!);
        }
        final matcher = compiled.value!.matcher;
        final matchFromRoot = compiled.value!.matchFromWorkspaceRoot;

        final collected = FsGlobMatcher.collectWorkspaceFiles(
          baseRes.value!,
          namespace: ns,
        );
        final matched = <CollectedWorkspaceFile>[];
        for (final entry in collected) {
          final targetRel =
              matchFromRoot ? entry.relFromWorkspaceRoot : entry.relFromBase;
          if (matcher.matches(targetRel)) {
            matched.add(entry);
          }
        }
        matched.sort((a, b) => a.virtualPath.compareTo(b.virtualPath));

        if (matched.length > maxCandidates) {
          return SyscallResult<ResolvedRankCandidates>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'TOO_MANY_CANDIDATES',
              message:
                  'Glob pattern matched ${matched.length} files, exceeding maxCandidates ($maxCandidates).',
              recoverable: true,
              hint:
                  'Narrow candidates.subpath or candidates.pattern, or increase maxCandidates (up to $maxRankCandidates).',
              details: <String, dynamic>{
                'matchedCount': matched.length,
                'maxCandidates': maxCandidates,
              },
            ),
          );
        }

        final candidates = <ResolvedRankCandidate>[];
        var skippedBinary = 0;
        var skippedOversized = 0;
        for (var i = 0; i < matched.length; i++) {
          final entry = matched[i];
          final file = File(entry.hostPath);
          final FileStat stat;
          try {
            stat = file.statSync();
          } on FileSystemException {
            continue;
          }
          if (stat.size > maxSingleVfsFileBytes) {
            skippedOversized++;
            continue;
          }
          final List<int> bytes;
          try {
            bytes = file.readAsBytesSync();
          } on FileSystemException {
            continue;
          }
          if (bytes.length > maxSingleVfsFileBytes) {
            skippedOversized++;
            continue;
          }
          final text = Utf8TextGuard.tryDecodeStrictUtf8(
            bytes,
            rejectNulByte: true,
          );
          if (text == null) {
            skippedBinary++;
            continue;
          }
          candidates.add(
            ResolvedRankCandidate(
              inputIndex: i,
              sortKey: entry.virtualPath,
              resultMetadata: <String, dynamic>{
                'kind': 'vfs_file',
                'path': entry.virtualPath,
                'byteLength': bytes.length,
              },
              textContent: text,
              textByteLength: bytes.length,
            ),
          );
        }

        return SyscallResult<ResolvedRankCandidates>.success(
          ResolvedRankCandidates(
            kind: 'vfs_glob',
            candidates: candidates,
            skippedBinaryOrNonUtf8: skippedBinary,
            skippedOversized: skippedOversized,
          ),
        );

      case 'vfs_files':
        final err = _checkAllowedKeys(
          candidatesObj,
          const <String>{'kind', 'paths'},
          contextLabel: 'candidates(vfs_files)',
        );
        if (err != null) {
          return SyscallResult<ResolvedRankCandidates>.failure(err);
        }
        final rawPaths = candidatesObj['paths'];
        if (rawPaths is! List ||
            rawPaths.isEmpty ||
            rawPaths.length > maxRankCandidates) {
          return const SyscallResult<ResolvedRankCandidates>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PATHS',
              message:
                  'candidates.paths must be an array of 1..$maxRankCandidates paths.',
              recoverable: false,
            ),
          );
        }
        final candidates = <ResolvedRankCandidate>[];
        for (var i = 0; i < rawPaths.length; i++) {
          final item = rawPaths[i];
          if (item is! String || item.trim().isEmpty) {
            return const SyscallResult<ResolvedRankCandidates>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_PATH',
                message:
                    'Each entry in candidates.paths must be a non-empty string.',
                recoverable: false,
              ),
            );
          }
          final readRes = _readVfsTextFile(
            namespace: execContext.pcb.namespace,
            cspace: execContext.pcb.cspace,
            rawPath: item,
            maxBytes: maxSingleVfsFileBytes,
          );
          if (!readRes.ok || readRes.value == null) {
            return SyscallResult<ResolvedRankCandidates>.failure(
              readRes.error!,
            );
          }
          final file = readRes.value!;
          candidates.add(
            ResolvedRankCandidate(
              inputIndex: i,
              sortKey: file.virtualPath,
              resultMetadata: <String, dynamic>{
                'kind': 'vfs_file',
                'path': file.virtualPath,
                'byteLength': file.byteLength,
              },
              textContent: file.text,
              textByteLength: file.byteLength,
            ),
          );
        }
        return SyscallResult<ResolvedRankCandidates>.success(
          ResolvedRankCandidates(kind: 'vfs_files', candidates: candidates),
        );

      case 'io_spill_chunks':
        final err = _checkAllowedKeys(
          candidatesObj,
          const <String>{'kind', 'path', 'linesPerChunk'},
          contextLabel: 'candidates(io_spill_chunks)',
        );
        if (err != null) {
          return SyscallResult<ResolvedRankCandidates>.failure(err);
        }
        final rawPath = candidatesObj['path'];
        if (rawPath is! String || rawPath.trim().isEmpty) {
          return const SyscallResult<ResolvedRankCandidates>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PATH',
              message: 'candidates.path must be a non-empty string.',
              recoverable: false,
            ),
          );
        }
        var linesPerChunk = defaultSpillLinesPerChunk;
        final rawLpc = candidatesObj['linesPerChunk'];
        if (rawLpc != null) {
          if (rawLpc is! int ||
              rawLpc < minSpillLinesPerChunk ||
              rawLpc > maxSpillLinesPerChunk) {
            return const SyscallResult<ResolvedRankCandidates>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_LINES_PER_CHUNK',
                message:
                    'candidates.linesPerChunk must be an integer between $minSpillLinesPerChunk and $maxSpillLinesPerChunk.',
                recoverable: false,
              ),
            );
          }
          linesPerChunk = rawLpc;
        }
        final spillRes = OwnSessionIoSpillReader.readOwnSpillFile(
          sessionContext: sessionContext,
          execContext: execContext,
          rawVirtualPath: rawPath,
          maxBytes: maxIoSpillRankBytes,
        );
        if (!spillRes.ok || spillRes.value == null) {
          return SyscallResult<ResolvedRankCandidates>.failure(spillRes.error!);
        }
        final spill = spillRes.value!;
        final lines = spill.text.isEmpty
            ? const <String>[]
            : const LineSplitter().convert(spill.text);
        if (lines.isEmpty) {
          return const SyscallResult<ResolvedRankCandidates>.success(
            ResolvedRankCandidates(
              kind: 'io_spill_chunks',
              candidates: <ResolvedRankCandidate>[],
            ),
          );
        }
        final chunkCount = (lines.length + linesPerChunk - 1) ~/ linesPerChunk;
        if (chunkCount > maxRankCandidates) {
          return SyscallResult<ResolvedRankCandidates>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'TOO_MANY_CANDIDATES',
              message:
                  'io_spill file produces $chunkCount chunks, exceeding limit ($maxRankCandidates).',
              recoverable: true,
              hint:
                  'Increase candidates.linesPerChunk (up to $maxSpillLinesPerChunk) to reduce chunk count.',
              details: <String, dynamic>{
                'chunkCount': chunkCount,
                'maxCandidates': maxRankCandidates,
              },
            ),
          );
        }
        final candidates = <ResolvedRankCandidate>[];
        for (var idx = 0; idx < chunkCount; idx++) {
          final start0 = idx * linesPerChunk;
          final end0 = math.min(start0 + linesPerChunk, lines.length);
          final chunkText = lines.sublist(start0, end0).join('\n');
          final chunkBytes = utf8.encode(chunkText).length;
          if (chunkBytes > maxSingleVfsFileBytes) {
            return SyscallResult<ResolvedRankCandidates>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'PAYLOAD_TOO_LARGE',
                message:
                    'io_spill chunk ${start0 + 1}..$end0 ($chunkBytes bytes) exceeds 128 KiB per-chunk limit.',
                recoverable: true,
                hint: 'Reduce candidates.linesPerChunk.',
              ),
            );
          }
          candidates.add(
            ResolvedRankCandidate(
              inputIndex: idx,
              sortKey: spill.virtualPath,
              startLine: start0 + 1,
              endLine: end0,
              resultMetadata: <String, dynamic>{
                'kind': 'io_spill_chunk',
                'path': spill.virtualPath,
                'startLine': start0 + 1,
                'endLine': end0,
                'byteLength': chunkBytes,
              },
              textContent: chunkText,
              textByteLength: chunkBytes,
            ),
          );
        }
        return SyscallResult<ResolvedRankCandidates>.success(
          ResolvedRankCandidates(
            kind: 'io_spill_chunks',
            candidates: candidates,
          ),
        );

      case 'images':
        final err = _checkAllowedKeys(
          candidatesObj,
          const <String>{'kind', 'items'},
          contextLabel: 'candidates(images)',
        );
        if (err != null) {
          return SyscallResult<ResolvedRankCandidates>.failure(err);
        }
        final rawItems = candidatesObj['items'];
        if (rawItems is! List ||
            rawItems.isEmpty ||
            rawItems.length > maxRankImageCandidates) {
          return const SyscallResult<ResolvedRankCandidates>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_IMAGE_CANDIDATES',
              message:
                  'candidates.items must be an array of 1..$maxRankImageCandidates image references.',
              recoverable: false,
            ),
          );
        }
        final perImageLimit = perImageByteLimit(provider);
        final candidates = <ResolvedRankCandidate>[];
        var totalImageBytes = 0;
        for (var i = 0; i < rawItems.length; i++) {
          final rawItem = rawItems[i];
          if (rawItem is! Map) {
            return const SyscallResult<ResolvedRankCandidates>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_IMAGE_REF',
                message: 'Each entry in candidates.items must be an object.',
                recoverable: false,
              ),
            );
          }
          final item = Map<String, dynamic>.from(rawItem);
          final resolvedImg = await _resolveImageRef(
            sessionContext: sessionContext,
            execContext: execContext,
            item: item,
            perImageLimit: perImageLimit,
          );
          if (!resolvedImg.ok || resolvedImg.value == null) {
            return SyscallResult<ResolvedRankCandidates>.failure(
              resolvedImg.error!,
            );
          }
          final img = resolvedImg.value!;
          totalImageBytes += img.input.bytes.length;
          if (totalImageBytes > maxTotalImagesBytes) {
            return const SyscallResult<ResolvedRankCandidates>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'IMAGE_SIZE_EXCEEDED',
                message: 'Combined image candidate size exceeds 12 MiB limit.',
                recoverable: false,
              ),
            );
          }
          candidates.add(
            ResolvedRankCandidate(
              inputIndex: i,
              sortKey: img.sortKey,
              resultMetadata: img.metadata,
              imageInput: img.input,
            ),
          );
        }
        return SyscallResult<ResolvedRankCandidates>.success(
          ResolvedRankCandidates(kind: 'images', candidates: candidates),
        );

      default:
        return SyscallResult<ResolvedRankCandidates>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_CANDIDATES_KIND',
            message: 'Unsupported candidates.kind "$kind".',
            recoverable: false,
          ),
        );
    }
  }

  /// Filters unified git-format diff output section by section against [namespace],
  /// removing any file section whose path is protected, denied, or outside allowed subpaths ([D-3008]).
  static String filterUnifiedDiffByNamespace(
    String rawDiff,
    VfsNamespace namespace,
  ) {
    if (rawDiff.isEmpty) {
      return '';
    }
    final lines = const LineSplitter().convert(rawDiff);
    final sections = <List<String>>[];
    List<String>? current;

    for (final line in lines) {
      if (line.startsWith('diff --git ')) {
        if (current != null) {
          sections.add(current);
        }
        current = <String>[line];
      } else if (current != null) {
        current.add(line);
      } else {
        // Preamble outside `diff --git` headers (drop to avoid leaking raw lines).
        continue;
      }
    }
    if (current != null) {
      sections.add(current);
    }

    final kept = <String>[];
    for (final section in sections) {
      final relPaths = _extractDiffSectionRelativePaths(section);
      if (relPaths.isEmpty) {
        continue;
      }
      var allAllowed = true;
      for (final rel in relPaths) {
        final virtualPath = '${VfsNamespace.virtualRoot}/$rel';
        if (namespace.shouldSkipEntry(virtualPath)) {
          allAllowed = false;
          break;
        }
        final check = namespace.resolveVirtualPath(
          virtualPath,
          allowRoot: false,
          checkProtected: true,
          checkSymlinks: true,
        );
        if (!check.ok) {
          allAllowed = false;
          break;
        }
      }
      if (allAllowed) {
        kept.add(section.join('\n'));
      }
    }
    return kept.join('\n');
  }

  static List<String> _extractDiffSectionRelativePaths(List<String> section) {
    final paths = <String>{};
    if (section.isEmpty) {
      return const <String>[];
    }
    final header = section.first;
    // Standard format: `diff --git a/<path> b/<path>`
    final match = RegExp(r'^diff --git a/(.+?) b/(.+)$').firstMatch(header);
    if (match != null) {
      final aPath = _unquoteGitPath(match.group(1)!);
      final bPath = _unquoteGitPath(match.group(2)!);
      if (aPath.isNotEmpty) {
        paths.add(aPath);
      }
      if (bPath.isNotEmpty) {
        paths.add(bPath);
      }
    }
    for (var i = 1; i < math.min(section.length, 6); i++) {
      final line = section[i];
      if (line.startsWith('--- a/')) {
        paths.add(_unquoteGitPath(line.substring('--- a/'.length)));
      } else if (line.startsWith('+++ b/')) {
        paths.add(_unquoteGitPath(line.substring('+++ b/'.length)));
      }
    }
    return paths.where((p) => p.isNotEmpty && p != '/dev/null').toList();
  }

  static String _unquoteGitPath(String raw) {
    final trimmed = raw.trim();
    if (trimmed.length >= 2 &&
        trimmed.startsWith('"') &&
        trimmed.endsWith('"')) {
      return trimmed.substring(1, trimmed.length - 1);
    }
    return trimmed;
  }

  static Future<
      SyscallResult<
          ({
            String diffText,
            int byteLength,
            List<String>? validatedPaths,
          })>> _resolveJjDiff({
    required ServiceCommandBindingContext sessionContext,
    required SyscallExecutionContext execContext,
    required Object? rawPaths,
  }) async {
    final ns = execContext.pcb.namespace;
    if (!ns.isWorkspaceMounted) {
      return const SyscallResult<
          ({
            String diffText,
            int byteLength,
            List<String>? validatedPaths,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'WORKSPACE_NOT_MOUNTED',
          message: 'Workspace is not mounted for this process; jj_diff denied.',
          recoverable: false,
        ),
      );
    }

    List<String>? validatedPaths;
    if (rawPaths != null) {
      if (rawPaths is! List ||
          rawPaths.isEmpty ||
          rawPaths.length > maxJjDiffPathsCount) {
        return const SyscallResult<
            ({
              String diffText,
              int byteLength,
              List<String>? validatedPaths,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PATHS',
            message:
                'jj_diff paths must be an array of 1..$maxJjDiffPathsCount strings.',
            recoverable: false,
          ),
        );
      }
      validatedPaths = <String>[];
      for (final item in rawPaths) {
        if (item is! String || item.trim().isEmpty) {
          return const SyscallResult<
              ({
                String diffText,
                int byteLength,
                List<String>? validatedPaths,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PATH',
              message: 'Each jj_diff path must be a non-empty string.',
              recoverable: false,
            ),
          );
        }
        final check = ns.resolveVirtualPath(
          item,
          allowRoot: false,
          checkProtected: true,
          checkSymlinks: true,
        );
        if (!check.ok || check.value == null) {
          return SyscallResult<
              ({
                String diffText,
                int byteLength,
                List<String>? validatedPaths,
              })>.failure(_nonRecoverable(check.error!));
        }
        if (check.value!.isSkillsMount) {
          return const SyscallResult<
              ({
                String diffText,
                int byteLength,
                List<String>? validatedPaths,
              })>.failure(
            SyscallError(
              code: SyscallErrorCode.eacces,
              reason: 'OUT_OF_WORKSPACE_SCOPE',
              message: 'jj_diff paths must reside inside /workspace.',
              recoverable: false,
            ),
          );
        }
        validatedPaths.add(check.value!.virtualPath);
      }
    }

    final targetRepoPath = execContext.pcb.jjWorkspaceRoot ??
        sessionContext.bootstrap.executionRoots.targetWorkspaceDir;
    final forceIgnoreWc = execContext.pcb.ring == ProtectionRing.ring3 &&
        !execContext.pcb.hasIsolatedJjWorkspace;

    final diffRes = await sessionContext.bootstrap.jjDriver.diff(
      rev: '@',
      paths: validatedPaths,
      namespaceOverride: ns,
      repositoryPath: targetRepoPath,
      forceIgnoreWorkingCopy: forceIgnoreWc,
    );
    if (!diffRes.ok || diffRes.value == null) {
      return SyscallResult<
          ({
            String diffText,
            int byteLength,
            List<String>? validatedPaths,
          })>.failure(diffRes.error!);
    }

    final rawDiffText = (diffRes.value!['diff'] as String?) ?? '';
    final filtered = filterUnifiedDiffByNamespace(rawDiffText, ns);
    final byteLen = utf8.encode(filtered).length;
    if (byteLen > maxJjDiffBytes) {
      return SyscallResult<
          ({
            String diffText,
            int byteLength,
            List<String>? validatedPaths,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PAYLOAD_TOO_LARGE',
          message:
              'jj_diff output ($byteLen bytes) exceeds 256 KiB UTF-8 limit.',
          recoverable: true,
          hint: 'Pass target.paths to narrow the diff scope.',
        ),
      );
    }

    return SyscallResult<
        ({
          String diffText,
          int byteLength,
          List<String>? validatedPaths,
        })>.success(
      (
        diffText: filtered,
        byteLength: byteLen,
        validatedPaths: validatedPaths,
      ),
    );
  }

  static SyscallResult<
      ({
        String virtualPath,
        String text,
        int byteLength,
        int? startLine,
        int? endLine,
      })> _readVfsTextFile({
    required VfsNamespace namespace,
    required CapabilityTable cspace,
    required String rawPath,
    required int maxBytes,
    int? startLine,
    int? endLine,
  }) {
    final resolvedRes = namespace.resolveVirtualPath(
      rawPath,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolvedRes.ok || resolvedRes.value == null) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(_nonRecoverable(resolvedRes.error!));
    }
    final resolved = resolvedRes.value!;
    if (resolved.isSkillsMount) {
      final skillErr = FsSearchOps.checkSkillsReadAccess(
        resolved: resolved,
        effectiveNamespace: namespace,
        cspace: cspace,
      );
      if (skillErr != null) {
        return SyscallResult<
            ({
              String virtualPath,
              String text,
              int byteLength,
              int? startLine,
              int? endLine,
            })>.failure(_nonRecoverable(skillErr));
      }
    }

    final entityType = FileSystemEntity.typeSync(
      resolved.hostPath,
      followLinks: true,
    );
    if (entityType == FileSystemEntityType.notFound) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'FILE_NOT_FOUND',
          message: 'File "${resolved.virtualPath}" does not exist.',
          recoverable: false,
        ),
      );
    }
    if (entityType != FileSystemEntityType.file) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_FILE',
          message: 'Path "${resolved.virtualPath}" is not a regular file.',
          recoverable: false,
        ),
      );
    }

    final file = File(resolved.hostPath);
    final FileStat stat;
    try {
      stat = file.statSync();
    } on FileSystemException catch (e) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'FILE_READ_ERROR',
          message: 'Failed to stat "${resolved.virtualPath}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    final preReadLimit = (startLine != null || endLine != null)
        ? maxLineRangeSourceFileBytes
        : maxBytes;
    if (stat.size > preReadLimit) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PAYLOAD_TOO_LARGE',
          message:
              'File "${resolved.virtualPath}" (${stat.size} bytes) exceeds limit ($preReadLimit bytes).',
          recoverable: false,
        ),
      );
    }

    final List<int> bytes;
    try {
      bytes = file.readAsBytesSync();
    } on FileSystemException catch (e) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'FILE_READ_ERROR',
          message: 'Failed to read "${resolved.virtualPath}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    final decoded = Utf8TextGuard.tryDecodeStrictUtf8(
      bytes,
      rejectNulByte: true,
    );
    if (decoded == null) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_OR_INVALID_UTF8',
          message:
              'File "${resolved.virtualPath}" is binary or invalid UTF-8.',
          recoverable: false,
        ),
      );
    }

    final sliced = _applyOptionalLineSlice(
      decoded,
      startLine: startLine,
      endLine: endLine,
      maxBytes: maxBytes,
    );
    if (!sliced.ok || sliced.value == null) {
      return SyscallResult<
          ({
            String virtualPath,
            String text,
            int byteLength,
            int? startLine,
            int? endLine,
          })>.failure(sliced.error!);
    }

    return SyscallResult<
        ({
          String virtualPath,
          String text,
          int byteLength,
          int? startLine,
          int? endLine,
        })>.success(
      (
        virtualPath: resolved.virtualPath,
        text: sliced.value!.text,
        byteLength: sliced.value!.byteLength,
        startLine: sliced.value!.startLine,
        endLine: sliced.value!.endLine,
      ),
    );
  }

  static Future<
      SyscallResult<
          ({
            DecisionImageInput input,
            String sortKey,
            Map<String, dynamic> metadata,
          })>> _resolveImageRef({
    required ServiceCommandBindingContext sessionContext,
    required SyscallExecutionContext execContext,
    required Map<String, dynamic> item,
    required int perImageLimit,
  }) async {
    final kind = item['kind'];
    if (kind == 'vfs_image') {
      final err = _checkAllowedKeys(
        item,
        const <String>{'kind', 'path'},
        contextLabel: 'image(vfs_image)',
      );
      if (err != null) {
        return SyscallResult<
            ({
              DecisionImageInput input,
              String sortKey,
              Map<String, dynamic> metadata,
            })>.failure(err);
      }
      final rawPath = item['path'];
      if (rawPath is! String || rawPath.trim().isEmpty) {
        return const SyscallResult<
            ({
              DecisionImageInput input,
              String sortKey,
              Map<String, dynamic> metadata,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PATH',
            message: 'vfs_image.path must be a non-empty string.',
            recoverable: false,
          ),
        );
      }
      final res = _resolveVfsImage(
        namespace: execContext.pcb.namespace,
        cspace: execContext.pcb.cspace,
        rawPath: rawPath,
        perImageLimit: perImageLimit,
      );
      if (!res.ok || res.value == null) {
        return SyscallResult<
            ({
              DecisionImageInput input,
              String sortKey,
              Map<String, dynamic> metadata,
            })>.failure(res.error!);
      }
      final v = res.value!;
      return SyscallResult<
          ({
            DecisionImageInput input,
            String sortKey,
            Map<String, dynamic> metadata,
          })>.success(
        (
          input: v.input,
          sortKey: v.virtualPath,
          metadata: <String, dynamic>{
            'kind': 'vfs_image',
            'path': v.virtualPath,
            'mimeType': v.input.mimeType,
            'width': v.width,
            'height': v.height,
            'byteLength': v.input.bytes.length,
          },
        ),
      );
    }

    if (kind == 'media') {
      final err = _checkAllowedKeys(
        item,
        const <String>{'kind', 'mediaId'},
        contextLabel: 'image(media)',
      );
      if (err != null) {
        return SyscallResult<
            ({
              DecisionImageInput input,
              String sortKey,
              Map<String, dynamic> metadata,
            })>.failure(err);
      }
      final rawMediaId = item['mediaId'];
      if (rawMediaId is! String || rawMediaId.trim().isEmpty) {
        return const SyscallResult<
            ({
              DecisionImageInput input,
              String sortKey,
              Map<String, dynamic> metadata,
            })>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MEDIA_ID',
            message: 'media.mediaId must be a non-empty string.',
            recoverable: false,
          ),
        );
      }
      final res = await _resolveMediaImage(
        sessionContext: sessionContext,
        execContext: execContext,
        mediaId: rawMediaId.trim(),
        perImageLimit: perImageLimit,
      );
      if (!res.ok || res.value == null) {
        return SyscallResult<
            ({
              DecisionImageInput input,
              String sortKey,
              Map<String, dynamic> metadata,
            })>.failure(res.error!);
      }
      final m = res.value!;
      return SyscallResult<
          ({
            DecisionImageInput input,
            String sortKey,
            Map<String, dynamic> metadata,
          })>.success(
        (
          input: m.input,
          sortKey: m.ref.mediaId,
          metadata: <String, dynamic>{
            'kind': 'media',
            'mediaId': m.ref.mediaId,
            'mimeType': m.ref.mimeType,
            'width': m.ref.width,
            'height': m.ref.height,
            'byteLength': m.input.bytes.length,
          },
        ),
      );
    }

    return SyscallResult<
        ({
          DecisionImageInput input,
          String sortKey,
          Map<String, dynamic> metadata,
        })>.failure(
      SyscallError(
        code: SyscallErrorCode.einval,
        reason: 'INVALID_IMAGE_REF',
        message: 'Image reference kind must be "vfs_image" or "media" (got "$kind").',
        recoverable: false,
      ),
    );
  }

  static SyscallResult<
      ({
        DecisionImageInput input,
        String virtualPath,
        int width,
        int height,
      })> _resolveVfsImage({
    required VfsNamespace namespace,
    required CapabilityTable cspace,
    required String rawPath,
    required int perImageLimit,
  }) {
    final resolvedRes = namespace.resolveVirtualPath(
      rawPath,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolvedRes.ok || resolvedRes.value == null) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(_nonRecoverable(resolvedRes.error!));
    }
    final resolved = resolvedRes.value!;
    if (resolved.isSkillsMount) {
      final skillErr = FsSearchOps.checkSkillsReadAccess(
        resolved: resolved,
        effectiveNamespace: namespace,
        cspace: cspace,
      );
      if (skillErr != null) {
        return SyscallResult<
            ({
              DecisionImageInput input,
              String virtualPath,
              int width,
              int height,
            })>.failure(_nonRecoverable(skillErr));
      }
    }

    final entityType = FileSystemEntity.typeSync(
      resolved.hostPath,
      followLinks: true,
    );
    if (entityType == FileSystemEntityType.notFound) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'FILE_NOT_FOUND',
          message: 'Image file "${resolved.virtualPath}" does not exist.',
          recoverable: false,
        ),
      );
    }
    if (entityType != FileSystemEntityType.file) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_FILE',
          message: 'Path "${resolved.virtualPath}" is not a regular file.',
          recoverable: false,
        ),
      );
    }

    final file = File(resolved.hostPath);
    final FileStat stat;
    try {
      stat = file.statSync();
    } on FileSystemException catch (e) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'FILE_READ_ERROR',
          message: 'Failed to stat image "${resolved.virtualPath}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    if (stat.size > perImageLimit) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IMAGE_SIZE_EXCEEDED',
          message:
              'Image "${resolved.virtualPath}" (${stat.size} bytes) exceeds limit ($perImageLimit bytes).',
          recoverable: false,
        ),
      );
    }

    final Uint8List rawBytes;
    try {
      rawBytes = file.readAsBytesSync();
    } on FileSystemException catch (e) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'FILE_READ_ERROR',
          message: 'Failed to read image "${resolved.virtualPath}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    if (rawBytes.length > perImageLimit) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IMAGE_SIZE_EXCEEDED',
          message:
              'Image "${resolved.virtualPath}" (${rawBytes.length} bytes) exceeds limit ($perImageLimit bytes).',
          recoverable: false,
        ),
      );
    }

    final detectedMime = PureDartImageSanitizer.detectMimeType(rawBytes);
    if (detectedMime == null) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_IMAGE_FORMAT',
          message:
              'File "${resolved.virtualPath}" is not a supported still PNG/JPEG/WebP image.',
          recoverable: false,
        ),
      );
    }

    final sanitizedRes = PureDartImageSanitizer.validateAndStrip(
      bytes: rawBytes,
      declaredMimeType: detectedMime,
    );
    if (!sanitizedRes.ok || sanitizedRes.value == null) {
      return SyscallResult<
          ({
            DecisionImageInput input,
            String virtualPath,
            int width,
            int height,
          })>.failure(_nonRecoverable(sanitizedRes.error!));
    }

    final sanitized = sanitizedRes.value!;
    return SyscallResult<
        ({
          DecisionImageInput input,
          String virtualPath,
          int width,
          int height,
        })>.success(
      (
        input: DecisionImageInput(
          mimeType: sanitized.mimeType,
          bytes: sanitized.strippedBytes,
          sourceLabel: resolved.virtualPath,
        ),
        virtualPath: resolved.virtualPath,
        width: sanitized.width,
        height: sanitized.height,
      ),
    );
  }

  static Future<
      SyscallResult<({DecisionImageInput input, ImageAttachmentRef ref})>>
      _resolveMediaImage({
    required ServiceCommandBindingContext sessionContext,
    required SyscallExecutionContext execContext,
    required String mediaId,
    required int perImageLimit,
  }) async {
    if (execContext.pcb.profile == ProcessProfileId.webResearcher) {
      return const SyscallResult<
          ({DecisionImageInput input, ImageAttachmentRef ref})>.failure(
        SyscallError(
          code: SyscallErrorCode.eperm,
          reason: 'MEDIA_ACCESS_DENIED',
          message:
              'WebResearcher processes are not permitted to access media blobs.',
          recoverable: false,
        ),
      );
    }

    // Verify own-session history membership BEFORE touching MediaBlobStore ([D-3008] §3.1(4)).
    ImageAttachmentRef? matchedRef = _findMediaInTurns(
      execContext.pcb.memory.historySegment.turns,
      mediaId,
    );
    if (matchedRef == null &&
        sessionContext.bootstrap.pcb.pid != execContext.pcb.pid) {
      matchedRef = _findMediaInTurns(
        sessionContext.bootstrap.pcb.memory.historySegment.turns,
        mediaId,
      );
    }

    final dirtySwapBackend = sessionContext.bootstrap.dirtySwapBackend;
    if (matchedRef == null && dirtySwapBackend != null) {
      final candidatePids = <int>{
        execContext.pcb.pid,
        sessionContext.bootstrap.pcb.pid,
      };
      for (final page in execContext.pcb.memory.pageTable.pages) {
        if (page.swapMeta != null) {
          candidatePids.add(page.swapMeta!.pid);
        }
      }
      for (final page in sessionContext.bootstrap.pcb.memory.pageTable.pages) {
        if (page.swapMeta != null) {
          candidatePids.add(page.swapMeta!.pid);
        }
      }
      for (final pid in candidatePids) {
        final readRes = await dirtySwapBackend.readSwappedPages(
          sessionId: execContext.context.sessionId,
          pid: pid,
          pcb: pid == execContext.pcb.pid
              ? execContext.pcb
              : (pid == sessionContext.bootstrap.pcb.pid
                  ? sessionContext.bootstrap.pcb
                  : null),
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
      return SyscallResult<
          ({DecisionImageInput input, ImageAttachmentRef ref})>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'MEDIA_NOT_IN_CONTEXT_HISTORY',
          message:
              'Media "$mediaId" does not exist in this session\'s conversation history.',
          recoverable: false,
        ),
      );
    }

    final effectiveContextId =
        sessionContext.sessionKey?.contextId ??
        'session:${sessionContext.bootstrap.sessionId}';
    final blobRes = await sessionContext.bootstrap.mediaBlobStore.readBlob(
      contextId: effectiveContextId,
      sha256: matchedRef.sha256,
      mimeType: matchedRef.mimeType,
    );
    if (!blobRes.ok || blobRes.value == null) {
      return SyscallResult<
          ({DecisionImageInput input, ImageAttachmentRef ref})>.failure(
        _nonRecoverable(blobRes.error!),
      );
    }

    final bytes = blobRes.value!;
    if (bytes.length > perImageLimit) {
      return SyscallResult<
          ({DecisionImageInput input, ImageAttachmentRef ref})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IMAGE_SIZE_EXCEEDED',
          message:
              'Media "${matchedRef.mediaId}" (${bytes.length} bytes) exceeds limit ($perImageLimit bytes).',
          recoverable: false,
        ),
      );
    }

    return SyscallResult<
        ({DecisionImageInput input, ImageAttachmentRef ref})>.success(
      (
        input: DecisionImageInput(
          mimeType: matchedRef.mimeType,
          bytes: bytes,
          sourceLabel: 'media:${matchedRef.mediaId}',
        ),
        ref: matchedRef,
      ),
    );
  }

  static ImageAttachmentRef? _findMediaInTurns(
    Iterable<CanonicalTurn> turns,
    String mediaId,
  ) {
    for (final turn in turns) {
      if (turn is CanonicalUserTurn) {
        for (final img in turn.images) {
          if (img.mediaId == mediaId) {
            return img;
          }
        }
      }
    }
    return null;
  }

  static SyscallResult<({int? startLine, int? endLine})>
      _parseOptionalLineRange(Object? rawStart, Object? rawEnd) {
    int? startLine;
    int? endLine;
    if (rawStart != null) {
      if (rawStart is! int || rawStart < 1) {
        return const SyscallResult<({int? startLine, int? endLine})>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_LINE_RANGE',
            message: 'startLine must be an integer >= 1.',
            recoverable: false,
          ),
        );
      }
      startLine = rawStart;
    }
    if (rawEnd != null) {
      if (rawEnd is! int || rawEnd < 1) {
        return const SyscallResult<({int? startLine, int? endLine})>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_LINE_RANGE',
            message: 'endLine must be an integer >= 1.',
            recoverable: false,
          ),
        );
      }
      endLine = rawEnd;
    }
    if (startLine != null && endLine != null && endLine < startLine) {
      return const SyscallResult<({int? startLine, int? endLine})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_LINE_RANGE',
          message: 'endLine must be >= startLine.',
          recoverable: false,
        ),
      );
    }
    return SyscallResult<({int? startLine, int? endLine})>.success(
      (startLine: startLine, endLine: endLine),
    );
  }

  static SyscallResult<
      ({String text, int byteLength, int? startLine, int? endLine})>
      _applyOptionalLineSlice(
    String fullText, {
    int? startLine,
    int? endLine,
    required int maxBytes,
  }) {
    String slicedText = fullText;
    int? actualStart = startLine;
    int? actualEnd = endLine;

    if (startLine != null || endLine != null) {
      final lines = fullText.isEmpty
          ? const <String>[]
          : const LineSplitter().convert(fullText);
      if (lines.isEmpty) {
        slicedText = '';
        actualStart = startLine ?? 1;
        actualEnd = endLine ?? 1;
      } else {
        final s = startLine ?? 1;
        final e = math.min(endLine ?? lines.length, lines.length);
        if (s > lines.length) {
          slicedText = '';
          actualStart = s;
          actualEnd = e;
        } else {
          slicedText = lines.sublist(s - 1, e).join('\n');
          actualStart = s;
          actualEnd = e;
        }
      }
    }

    final byteLen = utf8.encode(slicedText).length;
    if (byteLen > maxBytes) {
      return SyscallResult<
          ({String text, int byteLength, int? startLine, int? endLine})>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'PAYLOAD_TOO_LARGE',
          message:
              'Selected text slice ($byteLen bytes) exceeds limit ($maxBytes bytes).',
          recoverable: false,
        ),
      );
    }

    return SyscallResult<
        ({String text, int byteLength, int? startLine, int? endLine})>.success(
      (
        text: slicedText,
        byteLength: byteLen,
        startLine: actualStart,
        endLine: actualEnd,
      ),
    );
  }

  static SyscallError? _checkAllowedKeys(
    Map<String, dynamic> map,
    Set<String> allowed, {
    required String contextLabel,
  }) {
    for (final key in map.keys) {
      if (!allowed.contains(key)) {
        return SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'UNKNOWN_ARGUMENT',
          message: 'Unexpected property "$key" in $contextLabel.',
          recoverable: false,
        );
      }
    }
    return null;
  }

  static SyscallError _nonRecoverable(SyscallError err) {
    if (!err.recoverable) {
      return err;
    }
    return SyscallError(
      code: err.code,
      reason: err.reason,
      message: err.message,
      recoverable: false,
      hint: err.hint,
      details: err.details,
    );
  }
}
