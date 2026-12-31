import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';
import 'package:glob/glob.dart';
import 'package:path/path.dart' as p;

import '../common/utf8_text_guard.dart';
import 'fs_glob_matcher.dart';
import 'fs_own_session_io_spill_reader.dart';

/// Read-only filesystem search and line-reading operations (`sys_read_lines`, `sys_glob`, `sys_grep`) ([D-011], [D-012], [D-1308]).
class FsSearchOps {
  const FsSearchOps({
    required this.namespace,
    required this.readCurrentCommitIdSafe,
    this.ioCapper,
    this.spillStateRootDir,
  });

  final VfsNamespace namespace;
  final Future<String?> Function({ProcessControlBlock? callerPcb})
      readCurrentCommitIdSafe;
  final IoPayloadCapper? ioCapper;
  final String? spillStateRootDir;

  /// Reads a 1-based closed line range from a UTF-8 text file in `/workspace` or read-only `/skills` ([D-012], [D-219]).
  Future<SyscallResult<Map<String, dynamic>>> readLines({
    required String path,
    int? startLine,
    int? endLine,
    VfsNamespace? namespaceOverride,
    CapabilityTable? cspace,
    String? callerSessionId,
  }) async {
    final effectiveNamespace = namespaceOverride ?? namespace;
    final effectiveStart = startLine ?? 1;
    final effectiveRequestedEnd = endLine ?? (effectiveStart + 199);

    if (effectiveStart < 1) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_LINE_RANGE',
          message: 'startLine must be >= 1 (got $startLine).',
          recoverable: true,
        ),
      );
    }
    if (effectiveRequestedEnd < effectiveStart) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_LINE_RANGE',
          message:
              'endLine ($effectiveRequestedEnd) must be >= startLine ($effectiveStart).',
          recoverable: true,
        ),
      );
    }

    if (ioCapper != null &&
        FsOwnSessionIoSpillReader.isStrictSpillVirtualPath(path)) {
      final spillRes = await FsOwnSessionIoSpillReader.readOwnSpillFile(
        rawVirtualPath: path,
        effectiveNamespace: effectiveNamespace,
        ioCapper: ioCapper!,
        spillStateRootDir: spillStateRootDir,
        callerSessionId: callerSessionId,
      );
      if (!spillRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(spillRes.error!);
      }
      final spill = spillRes.value!;
      return _buildReadLinesSuccess(
        virtualPath: spill.virtualPath,
        fileSha256: spill.sha256Hex,
        modifiedUtc: spill.modifiedUtc,
        byteLength: spill.bytes.length,
        decoded: spill.text,
        effectiveStart: effectiveStart,
        effectiveRequestedEnd: effectiveRequestedEnd,
      );
    }

    final resolvedResult = effectiveNamespace.resolveVirtualPath(
      path,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolvedResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(resolvedResult.error!);
    }
    final resolved = resolvedResult.value!;

    // Enforce SkillRegistry CSpace capability check for /skills/<name>/... reads ([D-219]).
    if (resolved.isSkillsMount) {
      final skillErr = checkSkillsReadAccess(
        resolved: resolved,
        effectiveNamespace: effectiveNamespace,
        cspace: cspace,
      );
      if (skillErr != null) {
        return SyscallResult<Map<String, dynamic>>.failure(skillErr);
      }
    }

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
              'Path "${resolved.virtualPath}" is a directory; use sys_glob or specify a file path.',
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
    final FileStat stat;
    try {
      final file = File(resolved.hostPath);
      stat = await file.stat();
      bytes = await file.readAsBytes();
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

    final fileSha256 = sha256.convert(bytes).toString();

    if (Utf8TextGuard.containsNulByte(bytes)) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'BINARY_FILE',
          message:
              'File "${resolved.virtualPath}" appears to be binary (contains NUL byte).',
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
          message:
              'File "${resolved.virtualPath}" is not valid UTF-8 text and cannot be read as lines.',
          recoverable: true,
        ),
      );
    }

    return _buildReadLinesSuccess(
      virtualPath: resolved.virtualPath,
      fileSha256: fileSha256,
      modifiedUtc: stat.modified.toUtc().toIso8601String(),
      byteLength: bytes.length,
      decoded: decoded,
      effectiveStart: effectiveStart,
      effectiveRequestedEnd: effectiveRequestedEnd,
    );
  }

  SyscallResult<Map<String, dynamic>> _buildReadLinesSuccess({
    required String virtualPath,
    required String fileSha256,
    required String modifiedUtc,
    required int byteLength,
    required String decoded,
    required int effectiveStart,
    required int effectiveRequestedEnd,
  }) {
    final lineSpans = computeLineSpans(decoded);
    final totalLines = lineSpans.length;

    final String content;
    final int clampedEnd;
    if (totalLines == 0 || effectiveStart > totalLines) {
      content = '';
      clampedEnd = math.min(effectiveRequestedEnd, totalLines);
    } else {
      clampedEnd = math.min(effectiveRequestedEnd, totalLines);
      final sliceStart = lineSpans[effectiveStart - 1].start;
      final sliceEnd = lineSpans[clampedEnd - 1].end;
      content = decoded.substring(sliceStart, sliceEnd);
    }

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'path': virtualPath,
      'sha256': fileSha256,
      'modifiedUtc': modifiedUtc,
      'byteLength': byteLength,
      'totalLines': totalLines,
      'startLine': effectiveStart,
      'endLine': clampedEnd,
      'content': content,
    });
  }

  /// Finds files matching [pattern] under [subpath] (default `/workspace`) ([D-011], [D-012]).
  Future<SyscallResult<Map<String, dynamic>>> glob({
    required String pattern,
    String? subpath,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
  }) async {
    final effectiveNamespace = namespaceOverride ?? namespace;
    final effectiveSubpath = subpath ??
        (effectiveNamespace.allowedWorkspaceSubpaths != null &&
                effectiveNamespace.allowedWorkspaceSubpaths!.length == 1
            ? effectiveNamespace.allowedWorkspaceSubpaths!.first
            : VfsNamespace.virtualRoot);

    final patternError = FsGlobMatcher.validatePatternSafety(
      pattern,
      namespace: effectiveNamespace,
      baseVirtualPath: effectiveSubpath,
    );
    if (patternError != null) {
      return SyscallResult<Map<String, dynamic>>.failure(patternError);
    }

    final baseResult = effectiveNamespace.resolveVirtualPath(
      effectiveSubpath,
      allowRoot: true,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!baseResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(baseResult.error!);
    }
    final baseRes = baseResult.value!;

    final baseType = FileSystemEntity.typeSync(
      baseRes.hostPath,
      followLinks: true,
    );
    if (baseType == FileSystemEntityType.notFound) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'DIRECTORY_NOT_FOUND',
          message: 'Subpath "${baseRes.virtualPath}" does not exist.',
          recoverable: true,
        ),
      );
    }
    if (baseType != FileSystemEntityType.directory) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_DIRECTORY',
          message: 'Subpath "${baseRes.virtualPath}" is not a directory.',
          recoverable: true,
        ),
      );
    }

    final compiled = FsGlobMatcher.compileGlobPattern(pattern);
    if (!compiled.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(compiled.error!);
    }
    final matcher = compiled.value!.matcher;
    final matchFromWorkspaceRoot = compiled.value!.matchFromWorkspaceRoot;

    final files = FsGlobMatcher.collectWorkspaceFiles(
      baseRes,
      namespace: effectiveNamespace,
    );
    final matches = <String>[];
    for (final file in files) {
      final candidate = matchFromWorkspaceRoot
          ? file.relFromWorkspaceRoot
          : file.relFromBase;
      if (matcher.matches(candidate)) {
        matches.add(file.virtualPath);
      }
    }
    matches.sort();

    final commitId = await readCurrentCommitIdSafe(callerPcb: callerPcb);

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'basePath': baseRes.virtualPath,
      'matches': matches,
      'totalCount': matches.length,
      'commitId': ?commitId,
    });
  }

  /// Searches UTF-8 text files under [subpath] for [pattern] ([D-011], [D-012]).
  Future<SyscallResult<Map<String, dynamic>>> grep({
    required String pattern,
    String? subpath,
    bool isRegex = false,
    bool caseSensitive = true,
    String? includeGlob,
    VfsNamespace? namespaceOverride,
    ProcessControlBlock? callerPcb,
    String? callerSessionId,
  }) async {
    final effectiveNamespace = namespaceOverride ?? namespace;
    if (pattern.isEmpty) {
      return const SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_GREP_PATTERN',
          message: 'Search pattern must not be empty.',
          recoverable: true,
        ),
      );
    }

    RegExp? regex;
    if (isRegex) {
      try {
        regex = RegExp(pattern, caseSensitive: caseSensitive);
      } on FormatException catch (e) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_REGEX',
            message: 'Invalid regular expression "$pattern": ${e.message}',
            recoverable: true,
          ),
        );
      }
    }

    final effectiveSubpath = subpath ??
        (effectiveNamespace.allowedWorkspaceSubpaths != null &&
                effectiveNamespace.allowedWorkspaceSubpaths!.length == 1
            ? effectiveNamespace.allowedWorkspaceSubpaths!.first
            : VfsNamespace.virtualRoot);

    Glob? includeMatcher;
    var includeBasenameOnly = false;
    if (includeGlob != null && includeGlob.trim().isNotEmpty) {
      final globErr = FsGlobMatcher.validatePatternSafety(
        includeGlob,
        namespace: effectiveNamespace,
        baseVirtualPath: effectiveSubpath,
      );
      if (globErr != null) {
        return SyscallResult<Map<String, dynamic>>.failure(globErr);
      }
      final compiledInclude = FsGlobMatcher.compileIncludeGlob(includeGlob);
      if (!compiledInclude.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(
          compiledInclude.error!,
        );
      }
      includeMatcher = compiledInclude.value!.matcher;
      includeBasenameOnly = compiledInclude.value!.basenameOnly;
    }

    if (ioCapper != null &&
        subpath != null &&
        FsOwnSessionIoSpillReader.isStrictSpillVirtualPath(subpath)) {
      final spillRes = await FsOwnSessionIoSpillReader.readOwnSpillFile(
        rawVirtualPath: subpath,
        effectiveNamespace: effectiveNamespace,
        ioCapper: ioCapper!,
        spillStateRootDir: spillStateRootDir,
        callerSessionId: callerSessionId,
      );
      if (!spillRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(spillRes.error!);
      }
      final spill = spillRes.value!;
      final matches = <Map<String, dynamic>>[];

      var shouldSearch = true;
      if (includeMatcher != null) {
        final fileName = p.posix.basename(spill.virtualPath);
        final relWs = spill.virtualPath
            .substring('${VfsNamespace.virtualRoot}/'.length);
        shouldSearch = includeBasenameOnly
            ? includeMatcher.matches(fileName)
            : (includeMatcher.matches(fileName) ||
                includeMatcher.matches(relWs));
      }

      if (shouldSearch) {
        final needleLower = caseSensitive ? pattern : pattern.toLowerCase();
        final lines = spill.text.isEmpty
            ? const <String>[]
            : const LineSplitter().convert(spill.text);
        for (var i = 0; i < lines.length; i++) {
          final lineText = lines[i];
          final isMatch = regex != null
              ? regex.hasMatch(lineText)
              : (caseSensitive
                  ? lineText.contains(pattern)
                  : lineText.toLowerCase().contains(needleLower));
          if (isMatch) {
            matches.add(<String, dynamic>{
              'path': spill.virtualPath,
              'line': i + 1,
              'text': lineText,
            });
          }
        }
      }

      final commitId = await readCurrentCommitIdSafe(callerPcb: callerPcb);
      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'matches': matches,
        'totalMatches': matches.length,
        'commitId': ?commitId,
      });
    }

    final baseResult = effectiveNamespace.resolveVirtualPath(
      effectiveSubpath,
      allowRoot: true,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!baseResult.ok) {
      return SyscallResult<Map<String, dynamic>>.failure(baseResult.error!);
    }
    final baseRes = baseResult.value!;

    final baseType = FileSystemEntity.typeSync(
      baseRes.hostPath,
      followLinks: true,
    );
    if (baseType == FileSystemEntityType.notFound) {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'PATH_NOT_FOUND',
          message: 'Subpath "${baseRes.virtualPath}" does not exist.',
          recoverable: true,
        ),
      );
    }

    final List<CollectedWorkspaceFile> candidateFiles;
    if (baseType == FileSystemEntityType.file) {
      final relWs = baseRes.relativeSegments.join('/');
      candidateFiles = <CollectedWorkspaceFile>[
        CollectedWorkspaceFile(
          virtualPath: baseRes.virtualPath,
          hostPath: baseRes.hostPath,
          relFromWorkspaceRoot: relWs,
          relFromBase: p.posix.basename(relWs),
        ),
      ];
    } else if (baseType == FileSystemEntityType.directory) {
      candidateFiles = FsGlobMatcher.collectWorkspaceFiles(
        baseRes,
        namespace: effectiveNamespace,
      );
    } else {
      return SyscallResult<Map<String, dynamic>>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'UNSUPPORTED_FILE_TYPE',
          message:
              'Subpath "${baseRes.virtualPath}" is not a file or directory.',
          recoverable: true,
        ),
      );
    }

    candidateFiles.sort((a, b) => a.virtualPath.compareTo(b.virtualPath));

    final needleLower = caseSensitive ? pattern : pattern.toLowerCase();
    final matches = <Map<String, dynamic>>[];

    for (final file in candidateFiles) {
      if (includeMatcher != null) {
        final matchedInclude = includeBasenameOnly
            ? (includeMatcher.matches(p.posix.basename(file.relFromWorkspaceRoot)) ||
                includeMatcher.matches(file.relFromBase))
            : (includeMatcher.matches(file.relFromBase) ||
                includeMatcher.matches(file.relFromWorkspaceRoot));
        if (!matchedInclude) {
          continue;
        }
      }

      final List<int> bytes;
      try {
        bytes = await File(file.hostPath).readAsBytes();
      } on FileSystemException {
        continue;
      }
      final decoded = Utf8TextGuard.tryDecodeStrictUtf8(bytes);
      if (decoded == null) {
        continue;
      }

      final lines = decoded.isEmpty
          ? const <String>[]
          : const LineSplitter().convert(decoded);
      for (var i = 0; i < lines.length; i++) {
        final lineText = lines[i];
        final isMatch = regex != null
            ? regex.hasMatch(lineText)
            : (caseSensitive
                ? lineText.contains(pattern)
                : lineText.toLowerCase().contains(needleLower));
        if (isMatch) {
          matches.add(<String, dynamic>{
            'path': file.virtualPath,
            'line': i + 1,
            'text': lineText,
          });
        }
      }
    }

    final commitId = await readCurrentCommitIdSafe(callerPcb: callerPcb);

    return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
      'matches': matches,
      'totalMatches': matches.length,
      'commitId': ?commitId,
    });
  }

  /// Checks virtual read path resolution and `/skills` CSpace access prior to Stage 5 execution.
  SyscallError? checkReadPathPrecondition(
    String rawPath, {
    VfsNamespace? effectiveNamespace,
    CapabilityTable? cspace,
  }) {
    final activeNs = effectiveNamespace ?? namespace;
    if (ioCapper != null &&
        activeNs.isWorkspaceMounted &&
        FsOwnSessionIoSpillReader.isStrictSpillVirtualPath(rawPath)) {
      return null;
    }
    final resolved = activeNs.resolveVirtualPath(
      rawPath,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolved.ok) {
      return resolved.error;
    }
    if (resolved.value!.isSkillsMount) {
      return checkSkillsReadAccess(
        resolved: resolved.value!,
        effectiveNamespace: activeNs,
        cspace: cspace,
      );
    }
    return null;
  }

  /// Validates `/skills/<name>/...` read access against [SkillRegistry] and [cspace].
  static SyscallError? checkSkillsReadAccess({
    required VfsPathResolution resolved,
    required VfsNamespace effectiveNamespace,
    CapabilityTable? cspace,
  }) {
    final registry = effectiveNamespace.skillsMount;
    final skillName = resolved.skillName;
    if (registry == null || skillName == null) {
      return const SyscallError(
        code: SyscallErrorCode.eacces,
        reason: 'SKILLS_NOT_MOUNTED',
        message: '/skills is not mounted in this namespace.',
        recoverable: false,
      );
    }
    final manifest = registry.lookup(skillName);
    if (manifest == null) {
      return SyscallError(
        code: SyscallErrorCode.enoent,
        reason: 'SKILL_NOT_FOUND',
        message: 'Skill "$skillName" is not mounted under /skills.',
        recoverable: true,
      );
    }
    if (cspace != null) {
      return registry.checkAccess(cspace, effectiveNamespace, manifest);
    }
    return null;
  }

  /// Computes 0-based `[start, end)` character spans for each line in [text] (excluding line endings).
  static List<({int start, int end})> computeLineSpans(String text) {
    if (text.isEmpty) {
      return const <({int start, int end})>[];
    }
    final spans = <({int start, int end})>[];
    var lineStart = 0;
    var i = 0;
    while (i < text.length) {
      final unit = text.codeUnitAt(i);
      if (unit == 0x0D /* \r */) {
        spans.add((start: lineStart, end: i));
        if (i + 1 < text.length && text.codeUnitAt(i + 1) == 0x0A /* \n */) {
          i += 2;
        } else {
          i += 1;
        }
        lineStart = i;
      } else if (unit == 0x0A /* \n */) {
        spans.add((start: lineStart, end: i));
        i += 1;
        lineStart = i;
      } else {
        i += 1;
      }
    }
    if (lineStart < text.length) {
      spans.add((start: lineStart, end: text.length));
    }
    return spans;
  }
}
