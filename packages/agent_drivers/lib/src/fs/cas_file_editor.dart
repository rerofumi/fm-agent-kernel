import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;

import '../common/atomic_file_writer.dart';
import '../common/utf8_text_guard.dart';

/// Result of a unique text block replacement performed by [CasFileEditor.replaceUniqueBlock] ([D-1308]).
class CasBlockReplaceResult {
  const CasBlockReplaceResult({
    required this.updatedText,
    required this.matchedOffset,
    required this.matchedLength,
    required this.usedEolFallback,
  });

  final String updatedText;
  final int matchedOffset;
  final int matchedLength;
  final bool usedEolFallback;
}

/// Shared Compare-And-Swap (SHA-256) and EOL-preserving unique block file editor ([D-013], [D-1308]).
///
/// Reused by both `HostFsDriver` (`sys_edit_block`, `sys_write_file`) and
/// `SkillMutationDriver` (`sys_skill_patch`, `sys_memory_consolidate`, etc.)
/// so SHA-256 verification, unique block matching with CRLF/LF preservation,
/// and atomic UTF-8 persistence live in a single canonical implementation.
class CasFileEditor {
  const CasFileEditor({
    required this.namespace,
    required this.ensureTxForCaller,
    required this.syncSnapshotForCaller,
  });

  final VfsNamespace namespace;
  final Future<SyscallResult<Object?>?> Function(ProcessControlBlock? callerPcb)
      ensureTxForCaller;
  final Future<SyscallResult<Object?>?> Function(ProcessControlBlock? callerPcb)
      syncSnapshotForCaller;

  static final RegExp sha256Pattern = RegExp(r'^[0-9a-fA-F]{64}$');

  /// Returns whether [value] is a valid 64-character hex SHA-256 digest.
  static bool isValidSha256(String value) => sha256Pattern.hasMatch(value.trim());

  /// Computes lowercase hex SHA-256 for raw [bytes].
  static String computeSha256Bytes(List<int> bytes) =>
      sha256.convert(bytes).toString();

  /// Computes lowercase hex SHA-256 for UTF-8 encoded [text].
  static String computeSha256String(String text) =>
      computeSha256Bytes(utf8.encode(text));

  /// Replaces a unique occurrence of [oldBlock] with [newBlock] inside [text],
  /// automatically falling back to dominant-EOL normalization (`\r\n` vs `\n`)
  /// when [normalizeEolFallback] is enabled ([D-013], [D-1308]).
  static SyscallResult<CasBlockReplaceResult> replaceUniqueBlock({
    required String text,
    required String oldBlock,
    required String newBlock,
    required String targetLabel,
    bool normalizeEolFallback = true,
    SyscallErrorCode notFoundCode = SyscallErrorCode.econflict,
    String notFoundReason = 'TARGET_BLOCK_NOT_FOUND',
    String? notFoundMessage,
    String notFoundHint =
        'Inspect the file via sys_read_lines and supply an exact matching block.',
    String ambiguousReason = 'AMBIGUOUS_BLOCK_MATCH',
    String? ambiguousMessagePrefix,
    String? ambiguousHint =
        'Include additional surrounding context lines in oldBlock so it matches exactly once.',
    Map<String, dynamic>? ambiguousDetails,
  }) {
    if (oldBlock.isEmpty) {
      return const SyscallResult<CasBlockReplaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_OLD_BLOCK',
          message: 'Argument "oldBlock" must not be empty.',
          recoverable: true,
        ),
      );
    }

    var effectiveNewBlock = newBlock;
    var matchOffsets = findAllMatchOffsets(text, oldBlock);
    var matchedNeedleLength = oldBlock.length;
    var usedEolFallback = false;

    if (matchOffsets.isEmpty && normalizeEolFallback) {
      final dominantEol = detectDominantEol(text);
      final normalizedOld = normalizeEol(oldBlock, dominantEol);
      if (normalizedOld != oldBlock) {
        final normalizedMatches = findAllMatchOffsets(text, normalizedOld);
        if (normalizedMatches.isNotEmpty) {
          matchOffsets = normalizedMatches;
          matchedNeedleLength = normalizedOld.length;
          effectiveNewBlock = normalizeEol(newBlock, dominantEol);
          usedEolFallback = true;
        }
      }
    }

    if (matchOffsets.isEmpty) {
      return SyscallResult<CasBlockReplaceResult>.failure(
        SyscallError(
          code: notFoundCode,
          reason: notFoundReason,
          message:
              notFoundMessage ?? 'Target oldBlock was not found in "$targetLabel".',
          recoverable: true,
          hint: notFoundHint,
        ),
      );
    }

    if (matchOffsets.length > 1) {
      final prefix = ambiguousMessagePrefix ??
          'Target oldBlock matched ${matchOffsets.length} locations in "$targetLabel"; block must match uniquely.';
      return SyscallResult<CasBlockReplaceResult>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: ambiguousReason,
          message: prefix,
          recoverable: true,
          hint: ambiguousHint,
          details: ambiguousDetails ??
              <String, dynamic>{
                'path': targetLabel,
                'matchCount': matchOffsets.length,
              },
        ),
      );
    }

    final matchStart = matchOffsets.first;
    final updatedText = text.replaceRange(
      matchStart,
      matchStart + matchedNeedleLength,
      effectiveNewBlock,
    );
    return SyscallResult<CasBlockReplaceResult>.success(
      CasBlockReplaceResult(
        updatedText: updatedText,
        matchedOffset: matchStart,
        matchedLength: matchedNeedleLength,
        usedEolFallback: usedEolFallback,
      ),
    );
  }

  /// Atomically writes [bytes] to [hostPath], returning a [SyscallError] on I/O failure.
  static Future<SyscallError?> atomicWriteBytes(
    String hostPath,
    List<int> bytes,
  ) async {
    try {
      await AtomicFileWriter.writeBytesAtomic(hostPath, bytes);
      return null;
    } on FileSystemException catch (e) {
      return SyscallError(
        code: SyscallErrorCode.eio,
        reason: 'FILE_WRITE_FAILED',
        message: 'Failed to atomically write "$hostPath": ${e.message}',
        recoverable: false,
      );
    }
  }

  /// Atomically writes UTF-8 [content] to [hostPath] (creating parent dirs) and returns its SHA-256 digest.
  static Future<SyscallResult<String>> atomicWriteString(
    String hostPath,
    String content,
  ) async {
    final bytes = utf8.encode(content);
    try {
      final parentDir = Directory(p.dirname(hostPath));
      if (!parentDir.existsSync()) {
        await parentDir.create(recursive: true);
      }
      await AtomicFileWriter.writeBytesAtomic(hostPath, bytes);
      return SyscallResult<String>.success(computeSha256Bytes(bytes));
    } on FileSystemException catch (e) {
      return SyscallResult<String>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'FILE_WRITE_FAILED',
          message: 'Failed to atomically write "$hostPath": ${e.message}',
          recoverable: false,
        ),
      );
    }
  }

  /// Atomically replaces a unique [oldBlock] in an existing workspace file after CAS SHA-256 verification ([D-013]).
  Future<SyscallResult<Map<String, dynamic>>> editBlock({
    required String path,
    required String expectedSha256,
    required String oldBlock,
    required String newBlock,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  }) async {
    final effectiveNamespace = namespaceOverride ?? namespace;
    if (path.trim().isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "path" must be a non-empty string.',
          recoverable: true,
        ),
      );
    }
    final normalizedExpected = expectedSha256.trim().toLowerCase();
    if (!sha256Pattern.hasMatch(normalizedExpected)) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SHA256',
          message:
              'Argument "expectedSha256" must be a 64-character hex SHA-256 digest.',
          recoverable: true,
        ),
      );
    }
    if (oldBlock.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'EMPTY_OLD_BLOCK',
          message: 'Argument "oldBlock" must not be empty.',
          recoverable: true,
        ),
      );
    }

    final resolvedResult = effectiveNamespace.resolveWriteVirtualPath(
      path,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolvedResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(resolvedResult.error!);
    }
    final resolved = resolvedResult.value!;

    final entityType = FileSystemEntity.typeSync(
      resolved.hostPath,
      followLinks: true,
    );
    if (entityType == FileSystemEntityType.notFound) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'FILE_NOT_FOUND',
          message: 'File "${resolved.virtualPath}" does not exist.',
          recoverable: true,
        ),
      );
    }
    if (entityType == FileSystemEntityType.directory) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IS_DIRECTORY',
          message:
              'Path "${resolved.virtualPath}" is a directory and cannot be edited.',
          recoverable: true,
        ),
      );
    }
    if (entityType != FileSystemEntityType.file) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_REGULAR_FILE',
          message: 'Path "${resolved.virtualPath}" is not a regular file.',
          recoverable: true,
        ),
      );
    }

    final List<int> bytes;
    try {
      bytes = await File(resolved.hostPath).readAsBytes();
    } on FileSystemException catch (e) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'FILE_READ_FAILED',
          message: 'Failed to read "${resolved.virtualPath}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    final actualSha256 = computeSha256Bytes(bytes);
    if (actualSha256 != normalizedExpected) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'CAS_HASH_MISMATCH',
          message:
              'CAS SHA-256 mismatch for "${resolved.virtualPath}": expected $normalizedExpected, actual $actualSha256.',
          recoverable: true,
          hint:
              'Re-read "${resolved.virtualPath}" with sys_read_lines to obtain the latest sha256 and content.',
          details: <String, dynamic>{
            'path': resolved.virtualPath,
            'expectedSha256': normalizedExpected,
            'actualSha256': actualSha256,
          },
        ),
      );
    }

    if (Utf8TextGuard.containsNulByte(bytes)) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_FILE',
          message:
              'File "${resolved.virtualPath}" is binary and cannot be block-edited.',
          recoverable: true,
        ),
      );
    }

    final String decoded;
    try {
      decoded = Utf8TextGuard.decodeStrictUtf8OrThrow(
        bytes,
        rejectNulByte: false,
      );
    } on FormatException {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_FILE',
          message: 'File "${resolved.virtualPath}" is not valid UTF-8 text.',
          recoverable: true,
        ),
      );
    }

    final replacedRes = replaceUniqueBlock(
      text: decoded,
      oldBlock: oldBlock,
      newBlock: newBlock,
      targetLabel: resolved.virtualPath,
    );
    if (!replacedRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(replacedRes.error!);
    }

    // All preconditions passed: ensure CoW transaction isolation before touching disk.
    final txRes = await ensureTxForCaller(callerPcb);
    if (txRes != null && !txRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(txRes.error!);
    }

    final newBytes = utf8.encode(replacedRes.value!.updatedText);
    final writeErr = await atomicWriteBytes(resolved.hostPath, newBytes);
    if (writeErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(writeErr);
    }

    final newSha256 = computeSha256Bytes(newBytes);

    final syncRes = await syncSnapshotForCaller(callerPcb);
    if (syncRes != null && !syncRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(syncRes.error!);
    }

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'path': resolved.virtualPath,
      'previousSha256': actualSha256,
      'newSha256': newSha256,
      'bytesWritten': newBytes.length,
    });
  }

  /// Creates a new file or performs a CAS-verified whole-file overwrite ([D-013], OM-03).
  Future<SyscallResult<Map<String, dynamic>>> writeFile({
    required String path,
    required String content,
    String? expectedSha256,
    bool createOnly = false,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  }) async {
    final effectiveNamespace = namespaceOverride ?? namespace;
    if (path.trim().isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_ARGS',
          message: 'Argument "path" must be a non-empty string.',
          recoverable: true,
        ),
      );
    }
    String? normalizedExpected;
    if (expectedSha256 != null) {
      normalizedExpected = expectedSha256.trim().toLowerCase();
      if (!sha256Pattern.hasMatch(normalizedExpected)) {
        return const SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_SHA256',
            message:
                'Argument "expectedSha256" must be a 64-character hex SHA-256 digest when provided.',
            recoverable: true,
          ),
        );
      }
    }

    final resolvedResult = effectiveNamespace.resolveWriteVirtualPath(
      path,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolvedResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(resolvedResult.error!);
    }
    final resolved = resolvedResult.value!;

    final entityType = FileSystemEntity.typeSync(
      resolved.hostPath,
      followLinks: true,
    );
    if (entityType == FileSystemEntityType.directory) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'IS_DIRECTORY',
          message:
              'Path "${resolved.virtualPath}" is a directory and cannot be overwritten.',
          recoverable: true,
        ),
      );
    }

    final bool isCreateMode = createOnly || normalizedExpected == null;
    String? previousSha256;

    if (isCreateMode) {
      if (entityType != FileSystemEntityType.notFound) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eexist,
            reason: 'FILE_ALREADY_EXISTS_READ_FIRST',
            message:
                'File "${resolved.virtualPath}" already exists. Read it with sys_read_lines and provide expectedSha256 to update.',
            recoverable: true,
            hint:
                'Call sys_read_lines("${resolved.virtualPath}") first to obtain sha256, then pass expectedSha256 (with createOnly: false) or use sys_edit_block.',
          ),
        );
      }
    } else {
      if (entityType == FileSystemEntityType.notFound) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'FILE_NOT_FOUND',
            message:
                'File "${resolved.virtualPath}" does not exist for CAS update.',
            recoverable: true,
            hint: 'Omit expectedSha256 to create a new file.',
          ),
        );
      }
      if (entityType != FileSystemEntityType.file) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_A_REGULAR_FILE',
            message: 'Path "${resolved.virtualPath}" is not a regular file.',
            recoverable: true,
          ),
        );
      }

      final List<int> existingBytes;
      try {
        existingBytes = await File(resolved.hostPath).readAsBytes();
      } on FileSystemException catch (e) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'FILE_READ_FAILED',
            message: 'Failed to read "${resolved.virtualPath}": ${e.message}',
            recoverable: false,
          ),
        );
      }
      final actualSha256 = computeSha256Bytes(existingBytes);
      if (actualSha256 != normalizedExpected) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.econflict,
            reason: 'CAS_HASH_MISMATCH',
            message:
                'CAS SHA-256 mismatch for "${resolved.virtualPath}": expected $normalizedExpected, actual $actualSha256.',
            recoverable: true,
            hint:
                'Re-read "${resolved.virtualPath}" with sys_read_lines to obtain the latest sha256.',
            details: <String, dynamic>{
              'path': resolved.virtualPath,
              'expectedSha256': normalizedExpected,
              'actualSha256': actualSha256,
            },
          ),
        );
      }
      previousSha256 = actualSha256;
    }

    // All preconditions passed: ensure CoW transaction isolation before touching disk.
    final txRes = await ensureTxForCaller(callerPcb);
    if (txRes != null && !txRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(txRes.error!);
    }

    try {
      final parentDir = Directory(p.dirname(resolved.hostPath));
      if (!parentDir.existsSync()) {
        await parentDir.create(recursive: true);
      }
    } on FileSystemException catch (e) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'DIRECTORY_CREATE_FAILED',
          message:
              'Failed to create parent directory for "${resolved.virtualPath}": ${e.message}',
          recoverable: false,
        ),
      );
    }

    final newBytes = utf8.encode(content);
    final writeErr = await atomicWriteBytes(resolved.hostPath, newBytes);
    if (writeErr != null) {
      return SyscallResult<Map<String, dynamic>>.failure(writeErr);
    }

    final newSha256 = computeSha256Bytes(newBytes);

    final syncRes = await syncSnapshotForCaller(callerPcb);
    if (syncRes != null && !syncRes.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(syncRes.error!);
    }

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'path': resolved.virtualPath,
      'created': isCreateMode,
      'previousSha256': previousSha256,
      'newSha256': newSha256,
      'bytesWritten': newBytes.length,
    });
  }

  /// Checks write path resolution preconditions before Stage 5 execution.
  SyscallError? checkWritePathPrecondition(
    String rawPath, {
    VfsNamespace? effectiveNamespace,
  }) {
    final activeNs = effectiveNamespace ?? namespace;
    final resolved = activeNs.resolveWriteVirtualPath(
      rawPath,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    return resolved.ok ? null : resolved.error;
  }

  /// Finds all starting indices of [needle] in [haystack].
  static List<int> findAllMatchOffsets(String haystack, String needle) {
    if (needle.isEmpty) {
      return const <int>[];
    }
    final offsets = <int>[];
    var start = 0;
    while (start <= haystack.length - needle.length) {
      final idx = haystack.indexOf(needle, start);
      if (idx < 0) {
        break;
      }
      offsets.add(idx);
      start = idx + 1;
    }
    return offsets;
  }

  /// Detects dominant line ending (`\r\n` vs `\n`) in [text].
  static String detectDominantEol(String text) {
    var crlfCount = 0;
    var lfOnlyCount = 0;
    for (var i = 0; i < text.length; i++) {
      final unit = text.codeUnitAt(i);
      if (unit == 0x0D /* \r */) {
        if (i + 1 < text.length && text.codeUnitAt(i + 1) == 0x0A /* \n */) {
          crlfCount++;
          i++;
        }
      } else if (unit == 0x0A /* \n */) {
        lfOnlyCount++;
      }
    }
    if (crlfCount > 0 && crlfCount >= lfOnlyCount) {
      return '\r\n';
    }
    return '\n';
  }

  /// Normalizes all line endings in [input] to [targetEol] (`\r\n` or `\n`).
  static String normalizeEol(String input, String targetEol) {
    final unified = input.replaceAll('\r\n', '\n').replaceAll('\r', '\n');
    if (targetEol == '\r\n') {
      return unified.replaceAll('\n', '\r\n');
    }
    return unified;
  }
}
