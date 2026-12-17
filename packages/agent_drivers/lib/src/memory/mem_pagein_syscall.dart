import 'dart:convert';

import 'package:agent_kernel/agent_kernel.dart';

import '../fs/host_fs_driver.dart';
import '../jj/jj_driver.dart';
import '../skills/skill_directory_loader.dart';
import 'mem_pagein_media_handler.dart';

/// Shared execution context passed to each [CleanPageReplayHandler] ([D-1911]).
final class CleanPageReplayContext {
  const CleanPageReplayContext({
    required this.pageId,
    required this.page,
    required this.meta,
    required this.execContext,
    required this.hostFsDriver,
    required this.jjDriver,
    required this.skillSyscallDriver,
  });

  final String pageId;
  final ContextPage page;
  final CleanPageSourceMeta meta;
  final SyscallExecutionContext execContext;
  final HostFsDriver hostFsDriver;
  final JjDriver? jjDriver;
  final SkillSyscallDriver skillSyscallDriver;
}

/// Normalized result returned by a [CleanPageReplayHandler] before the shared
/// refresh-completion template updates `page.cleanSource`, `page.freshness`,
/// and `memory.pageTable.touchPage` ([D-1911]).
final class CleanPageReplayOutcome {
  const CleanPageReplayOutcome({
    required this.updatedMeta,
    required this.staleDetected,
    required this.source,
    required this.sourceTarget,
    required this.syscallName,
    required this.payloadFields,
  });

  final CleanPageSourceMeta updatedMeta;
  final bool staleDetected;
  final String source;
  final String sourceTarget;
  final String syscallName;
  final Map<String, dynamic> payloadFields;
}

/// Strategy interface for replaying a read-only Clean Page source syscall
/// during `sys_mem_pagein` ([D-208], [D-1911]).
abstract interface class CleanPageReplayHandler {
  Future<SyscallResult<CleanPageReplayOutcome>> replay(
    CleanPageReplayContext context,
  );
}

final class _ReadLinesReplayHandler implements CleanPageReplayHandler {
  const _ReadLinesReplayHandler();

  @override
  Future<SyscallResult<CleanPageReplayOutcome>> replay(
    CleanPageReplayContext context,
  ) async {
    final meta = context.meta;
    final readRes = await context.hostFsDriver.readLines(
      path: meta.virtualPath ?? (meta.replayArgs['path'] as String),
      startLine:
          meta.startLine ?? (meta.replayArgs['startLine'] as num?)?.toInt(),
      endLine: meta.endLine ?? (meta.replayArgs['endLine'] as num?)?.toInt(),
      namespaceOverride: context.execContext.pcb.namespace,
      cspace: context.execContext.pcb.cspace,
    );
    if (!readRes.ok) {
      final err = readRes.error!;
      if (err.code == SyscallErrorCode.enoent) {
        context.page.freshness = PageFreshnessStatus.deleted;
        return SyscallResult<CleanPageReplayOutcome>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'SOURCE_FILE_DELETED',
            message:
                'Source file "${meta.virtualPath}" for page "${context.pageId}" no longer exists.',
            recoverable: true,
          ),
        );
      }
      return SyscallResult<CleanPageReplayOutcome>.failure(err);
    }

    final data = readRes.value!;
    final newSha = data['sha256'] as String?;
    final newModified = data['modifiedUtc'] is String
        ? DateTime.tryParse(data['modifiedUtc'] as String)?.toUtc()
        : null;
    final newByteLength = (data['byteLength'] as num?)?.toInt();
    final staleDetected =
        newSha != null && meta.readSha256 != null && newSha != meta.readSha256;

    return SyscallResult<CleanPageReplayOutcome>.success(
      CleanPageReplayOutcome(
        updatedMeta: meta.copyWith(
          readSha256: newSha ?? meta.readSha256,
          readModifiedUtc: newModified ?? meta.readModifiedUtc,
          readByteLength: newByteLength ?? meta.readByteLength,
        ),
        staleDetected: staleDetected,
        source: 'clean_workspace',
        sourceTarget: meta.virtualPath ?? meta.syscallName,
        syscallName: meta.syscallName,
        payloadFields: <String, dynamic>{
          'previousSha256': meta.readSha256,
          'currentSha256': newSha,
          'startLine': data['startLine'],
          'endLine': data['endLine'],
          'totalLines': data['totalLines'],
          'content': data['content'],
        },
      ),
    );
  }
}

final class _SkillReadReplayHandler implements CleanPageReplayHandler {
  const _SkillReadReplayHandler();

  @override
  Future<SyscallResult<CleanPageReplayOutcome>> replay(
    CleanPageReplayContext context,
  ) async {
    final meta = context.meta;
    final skillName = extractSkillNameForPagein(meta);
    if (skillName == null || skillName.isEmpty) {
      return SyscallResult<CleanPageReplayOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'INVALID_SOURCE_META',
          message:
              'Clean Page "${context.pageId}" has no skill name recorded for sys_skill_read.',
          recoverable: true,
        ),
      );
    }
    final skillRes = await context.skillSyscallDriver.readSkill(
      name: skillName,
      cspace: context.execContext.pcb.cspace,
      namespace: context.execContext.pcb.namespace,
    );
    if (!skillRes.ok) {
      final err = skillRes.error!;
      if (err.code == SyscallErrorCode.enoent) {
        context.page.freshness = PageFreshnessStatus.deleted;
      }
      return SyscallResult<CleanPageReplayOutcome>.failure(err);
    }

    final data = skillRes.value!;
    final newSha = data['sha256'] as String?;
    final newModified = data['modifiedUtc'] is String
        ? DateTime.tryParse(data['modifiedUtc'] as String)?.toUtc()
        : null;
    final newByteLength = (data['byteLength'] as num?)?.toInt();
    final staleDetected =
        newSha != null && meta.readSha256 != null && newSha != meta.readSha256;

    return SyscallResult<CleanPageReplayOutcome>.success(
      CleanPageReplayOutcome(
        updatedMeta: meta.copyWith(
          readSha256: newSha ?? meta.readSha256,
          readModifiedUtc: newModified ?? meta.readModifiedUtc,
          readByteLength: newByteLength ?? meta.readByteLength,
        ),
        staleDetected: staleDetected,
        source: 'clean_skill',
        sourceTarget: meta.virtualPath ??
            (data['virtualPath'] as String? ?? skillName),
        syscallName: 'sys_skill_read',
        payloadFields: <String, dynamic>{
          'previousSha256': meta.readSha256,
          'currentSha256': newSha,
          'content': data['content'],
        },
      ),
    );
  }
}

final class _GlobReplayHandler implements CleanPageReplayHandler {
  const _GlobReplayHandler();

  @override
  Future<SyscallResult<CleanPageReplayOutcome>> replay(
    CleanPageReplayContext context,
  ) async {
    final meta = context.meta;
    final globRes = await context.hostFsDriver.glob(
      pattern: (meta.replayArgs['pattern'] as String?) ?? '*',
      subpath: meta.replayArgs['subpath'] as String?,
      namespaceOverride: context.execContext.pcb.namespace,
      callerPcb: context.execContext.pcb,
    );
    if (!globRes.ok) {
      return SyscallResult<CleanPageReplayOutcome>.failure(globRes.error!);
    }
    final data = globRes.value!;
    final newCommitId = data['commitId'] as String?;
    final staleDetected = newCommitId != null &&
        meta.readCommitId != null &&
        newCommitId != meta.readCommitId;

    return SyscallResult<CleanPageReplayOutcome>.success(
      CleanPageReplayOutcome(
        updatedMeta: meta.copyWith(
          readCommitId: newCommitId ?? meta.readCommitId,
        ),
        staleDetected: staleDetected,
        source: 'clean_vcs',
        sourceTarget: meta.syscallName,
        syscallName: meta.syscallName,
        payloadFields: <String, dynamic>{
          'previousCommitId': meta.readCommitId,
          'currentCommitId': newCommitId ?? meta.readCommitId,
          'matches': data['matches'],
          'totalCount': data['totalCount'],
        },
      ),
    );
  }
}

final class _GrepReplayHandler implements CleanPageReplayHandler {
  const _GrepReplayHandler();

  @override
  Future<SyscallResult<CleanPageReplayOutcome>> replay(
    CleanPageReplayContext context,
  ) async {
    final meta = context.meta;
    final grepRes = await context.hostFsDriver.grep(
      pattern: (meta.replayArgs['pattern'] as String?) ?? '',
      subpath: meta.replayArgs['subpath'] as String?,
      isRegex: (meta.replayArgs['isRegex'] as bool?) ?? false,
      caseSensitive: (meta.replayArgs['caseSensitive'] as bool?) ?? true,
      includeGlob: meta.replayArgs['includeGlob'] as String?,
      namespaceOverride: context.execContext.pcb.namespace,
      callerPcb: context.execContext.pcb,
    );
    if (!grepRes.ok) {
      return SyscallResult<CleanPageReplayOutcome>.failure(grepRes.error!);
    }
    final data = grepRes.value!;
    final newCommitId = data['commitId'] as String?;
    final staleDetected = newCommitId != null &&
        meta.readCommitId != null &&
        newCommitId != meta.readCommitId;

    return SyscallResult<CleanPageReplayOutcome>.success(
      CleanPageReplayOutcome(
        updatedMeta: meta.copyWith(
          readCommitId: newCommitId ?? meta.readCommitId,
        ),
        staleDetected: staleDetected,
        source: 'clean_vcs',
        sourceTarget: meta.syscallName,
        syscallName: meta.syscallName,
        payloadFields: <String, dynamic>{
          'previousCommitId': meta.readCommitId,
          'currentCommitId': newCommitId ?? meta.readCommitId,
          'matches': data['matches'],
          'totalMatches': data['totalMatches'],
        },
      ),
    );
  }
}

final class _JjReadReplayHandler implements CleanPageReplayHandler {
  const _JjReadReplayHandler(this._invoke);

  final Future<SyscallResult<Map<String, dynamic>>> Function(
    JjDriver jjDriver,
    CleanPageReplayContext context,
  ) _invoke;

  @override
  Future<SyscallResult<CleanPageReplayOutcome>> replay(
    CleanPageReplayContext context,
  ) async {
    final jjDriver = context.jjDriver;
    if (jjDriver == null) {
      return const SyscallResult<CleanPageReplayOutcome>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'JJ_DRIVER_UNAVAILABLE',
          message: 'JjDriver is not configured for sys_mem_pagein.',
          recoverable: false,
        ),
      );
    }

    final vcsRes = await _invoke(jjDriver, context);
    if (!vcsRes.ok) {
      return SyscallResult<CleanPageReplayOutcome>.failure(vcsRes.error!);
    }
    final meta = context.meta;
    final data = vcsRes.value!;
    final newCommitId = data['commitId'] as String?;
    final staleDetected = newCommitId != null &&
        meta.readCommitId != null &&
        newCommitId != meta.readCommitId;

    return SyscallResult<CleanPageReplayOutcome>.success(
      CleanPageReplayOutcome(
        updatedMeta: meta.copyWith(
          readCommitId: newCommitId ?? meta.readCommitId,
          readOpId: (data['opId'] as String?) ?? meta.readOpId,
        ),
        staleDetected: staleDetected,
        source: 'clean_vcs',
        sourceTarget: meta.syscallName,
        syscallName: meta.syscallName,
        payloadFields: <String, dynamic>{
          'previousCommitId': meta.readCommitId,
          'currentCommitId': newCommitId ?? meta.readCommitId,
          ...data,
        },
      ),
    );
  }
}

/// Strategy registry mapping Clean Page source syscall names to their
/// [CleanPageReplayHandler] implementations ([D-1911]).
final Map<String, CleanPageReplayHandler> defaultCleanPageReplayHandlers =
    Map<String, CleanPageReplayHandler>.unmodifiable(
  <String, CleanPageReplayHandler>{
    'sys_read_lines': const _ReadLinesReplayHandler(),
    'sys_skill_read': const _SkillReadReplayHandler(),
    'sys_glob': const _GlobReplayHandler(),
    'sys_grep': const _GrepReplayHandler(),
    'sys_jj_status': _JjReadReplayHandler(
      (jjDriver, ctx) => jjDriver.status(
        atOp: ctx.meta.replayArgs['atOp'] as String?,
        forceIgnoreWorkingCopy: true,
        repositoryPath: ctx.execContext.pcb.jjWorkspaceRoot,
      ),
    ),
    'sys_jj_log': _JjReadReplayHandler(
      (jjDriver, ctx) => jjDriver.log(
        revset: (ctx.meta.replayArgs['revset'] as String?) ?? '::@ | @-',
        limit: (ctx.meta.replayArgs['limit'] as num?)?.toInt() ?? 20,
        atOp: ctx.meta.replayArgs['atOp'] as String?,
        forceIgnoreWorkingCopy: true,
        repositoryPath: ctx.execContext.pcb.jjWorkspaceRoot,
      ),
    ),
    'sys_jj_conflicts': _JjReadReplayHandler(
      (jjDriver, ctx) => jjDriver.inspectConflictsNonDestructive(
        rev: (ctx.meta.replayArgs['rev'] as String?) ?? '@',
        namespaceOverride: ctx.execContext.pcb.namespace,
        repositoryPath: ctx.execContext.pcb.jjWorkspaceRoot,
      ),
    ),
    'sys_jj_diff': _JjReadReplayHandler((jjDriver, ctx) {
      final rawPaths = ctx.meta.replayArgs['paths'];
      final paths = rawPaths is List
          ? rawPaths.whereType<String>().toList(growable: false)
          : null;
      return jjDriver.diff(
        rev: (ctx.meta.replayArgs['rev'] as String?) ?? '@',
        paths: paths,
        atOp: ctx.meta.replayArgs['atOp'] as String?,
        forceIgnoreWorkingCopy: true,
        namespaceOverride: ctx.execContext.pcb.namespace,
        repositoryPath: ctx.execContext.pcb.jjWorkspaceRoot,
      );
    }),
  },
);

/// Builds the Segment 0 [SyscallToolSchema] for `sys_mem_pagein` ([D-202], [D-208], [D-1711]).
SyscallToolSchema buildMemPageinToolSchema() {
  return SyscallToolSchema(
    name: 'sys_mem_pagein',
    description:
        'Reload an evicted/stale Clean Page or swapped Dirty Page by pageId (e.g. "pg_0003"), '
        'OR re-project a previously attached image from conversation history into Segment 2 for the next 1 LLM step by mediaId (e.g. "img_0123456789abcdef"), '
        'without mutating earlier conversation history.',
    parametersJsonSchema: const <String, dynamic>{
      'type': 'object',
      'properties': <String, dynamic>{
        'pageId': <String, dynamic>{
          'type': 'string',
          'description':
              'Clean Page or SummaryPage identifier shown in [PageOut ...], [SummaryPage ...], or [Context Page Directory] (e.g. "pg_0003"). Mutually exclusive with mediaId.',
        },
        'mediaId': <String, dynamic>{
          'type': 'string',
          'description':
              'Image identifier shown in an [ImageRef img_...] history stub (e.g. "img_0123456789abcdef") to visually re-inspect on the next LLM step. Mutually exclusive with pageId.',
        },
      },
      'additionalProperties': false,
    },
  );
}

final RegExp _pageIdPattern = RegExp(r'^pg_[0-9]+$');

/// Builds the kernel `sys_mem_pagein` [SyscallDefinition] ([D-202], [D-208], [D-317], [D-806], [D-1711], [D-1911]).
SyscallDefinition buildMemPageinSyscallDefinition({
  required HostFsDriver hostFsDriver,
  JjDriver? jjDriver,
  PageFreshnessChecker? freshnessChecker,
  DirtySwapBackend? dirtySwapBackend,
  SecretRedactor? redactor,
  SkillSyscallDriver skillSyscallDriver = const SkillSyscallDriver(),
  MediaBlobStore? mediaBlobStore,
  String Function()? contextIdProvider,
  Map<String, CleanPageReplayHandler>? replayHandlers,
}) {
  final effectiveHandlers = replayHandlers ?? defaultCleanPageReplayHandlers;

  return SyscallDefinition(
    name: 'sys_mem_pagein',
    requiredRight: CapRight.memManage,
    kind: 'read',
    applyIoCap: true,
    validateArgs: (args) => SyscallArgsReader.validate(args, (r) {
      final hasPageId = args.containsKey('pageId') && args['pageId'] != null;
      final hasMediaId =
          args.containsKey('mediaId') && args['mediaId'] != null;

      if (hasPageId && hasMediaId) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'AMBIGUOUS_PAGEIN_TARGET',
            message: 'Specify either pageId or mediaId, not both.',
            recoverable: true,
          ),
        );
      }

      if (!hasPageId && !hasMediaId) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_PAGE_ID',
            message:
                'Argument "pageId" must be a non-empty page identifier like "pg_0001".',
            recoverable: true,
          ),
        );
      }

      if (hasPageId) {
        final pageId = r.requireString(
          'pageId',
          trim: true,
          allowEmpty: false,
          reason: 'INVALID_PAGE_ID',
          message:
              'Argument "pageId" must be a non-empty page identifier like "pg_0001".',
        );
        if (!_pageIdPattern.hasMatch(pageId)) {
          throw const SyscallArgValidationException(
            SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'INVALID_PAGE_ID',
              message:
                  'Argument "pageId" must be a non-empty page identifier like "pg_0001".',
              recoverable: true,
            ),
          );
        }
        return;
      }

      final mediaId = r.requireString(
        'mediaId',
        trim: true,
        allowEmpty: false,
        reason: 'INVALID_MEDIA_ID',
        message:
            'Argument "mediaId" must be a valid image identifier like "img_0123456789abcdef".',
      );
      if (!ImageAttachmentRef.isValidMediaId(mediaId)) {
        throw const SyscallArgValidationException(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'INVALID_MEDIA_ID',
            message:
                'Argument "mediaId" must be a valid image identifier like "img_0123456789abcdef".',
            recoverable: true,
          ),
        );
      }
    }),
    evaluatePolicy: (_, _) async => RingDecision.allow,
    resultSummaryBuilder: (args, result) {
      if (!result.ok || result.value == null) {
        return null;
      }
      final val = result.value!;
      if (val['source'] == 'media_blob') {
        return <String, dynamic>{
          'mediaId': val['mediaId'],
          'source': 'media_blob',
          'mimeType': val['mimeType'],
        };
      }
      return <String, dynamic>{
        'pageId': val['pageId'],
        'source': val['source'],
        'wasStale': val['wasStale'] ?? false,
      };
    },
    handler: (execContext) async {
      final rawMediaId = execContext.args['mediaId'];
      if (rawMediaId != null) {
        return MemPageinMediaHandler.handleMediaPagein(
          execContext: execContext,
          mediaId: (rawMediaId as String).trim(),
          dirtySwapBackend: dirtySwapBackend,
          mediaBlobStore: mediaBlobStore,
          contextIdProvider: contextIdProvider,
        );
      }

      final pageId = (execContext.args['pageId'] as String).trim();
      final memory = execContext.pcb.memory;
      final page = memory.pageTable.lookup(pageId);
      if (page == null) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.enoent,
            reason: 'PAGE_NOT_FOUND',
            message: 'Page "$pageId" was not found in this process PageTable.',
            recoverable: true,
          ),
        );
      }

      final swapMeta = page.swapMeta;
      if (swapMeta != null) {
        if (dirtySwapBackend == null) {
          return SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eio,
              reason: 'DIRTY_SWAP_BACKEND_UNAVAILABLE',
              message:
                  'DirtySwapBackend is not configured to restore swapped page "$pageId".',
              recoverable: false,
            ),
          );
        }
        final isSummary = pageId == swapMeta.summaryPageId;
        final readRes = await dirtySwapBackend.readSwappedPages(
          sessionId: execContext.context.sessionId,
          pid: execContext.pcb.pid,
          pcb: execContext.pcb,
          pageId: isSummary ? null : pageId,
          swapBatchId: isSummary ? swapMeta.swapBatchId : null,
        );
        if (!readRes.ok) {
          return SyscallResult<Map<String, dynamic>>.failure(readRes.error!);
        }
        final records = readRes.value!;
        final formatted = _formatSwappedRecords(records, redactor: redactor);
        return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
          'pageId': pageId,
          'source': 'dirty_swap',
          'swapBatchId': swapMeta.swapBatchId,
          'summaryPageId': swapMeta.summaryPageId,
          'restoredPageIds':
              records.map((r) => r.pageId).toList(growable: false),
          'wasStale': false,
          'content': formatted,
        });
      }

      final meta = page.cleanSource;
      if (page.dirty || meta == null) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'NOT_CLEAN_PAGE',
            message:
                'Page "$pageId" is not a Clean Page and cannot be reloaded via sys_mem_pagein.',
            recoverable: true,
          ),
        );
      }

      // Re-verify process capability and VFS scope for the underlying Clean Page source ([D-208]).
      final requiredSourceRight = _requiredRightForSource(meta);
      if (!execContext.pcb.cspace.hasRight(
        execContext.context.capHandle,
        requiredSourceRight,
      )) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'MISSING_SOURCE_CAPABILITY',
            message:
                'Process ${execContext.pcb.pid} lacks ${requiredSourceRight.name} required to reload page "$pageId".',
            recoverable: false,
          ),
        );
      }

      if (meta.sourceKind == CleanSourceKind.workspaceFile ||
          meta.sourceKind == CleanSourceKind.skillFile) {
        final isSnapshotSkillPagein = meta.syscallName == 'sys_skill_read' &&
            (() {
              final sName = extractSkillNameForPagein(meta);
              final m = sName == null
                  ? null
                  : execContext.pcb.namespace.skillsMount?.lookup(sName);
              return m != null &&
                  m.snapshotContent != null &&
                  m.snapshotSha256 != null;
            })();
        if (!isSnapshotSkillPagein) {
          final vPath = meta.virtualPath;
          if (vPath == null || vPath.trim().isEmpty) {
            return SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.einval,
                reason: 'INVALID_SOURCE_META',
                message: 'Clean Page "$pageId" has no virtualPath recorded.',
                recoverable: true,
              ),
            );
          }
          final scopeCheck = execContext.pcb.namespace.resolveVirtualPath(
            vPath,
            allowRoot: false,
            checkProtected: true,
            checkSymlinks: true,
          );
          if (!scopeCheck.ok) {
            return SyscallResult<Map<String, dynamic>>.failure(
              scopeCheck.error!,
            );
          }
        }
      }

      // Determine whether the page was stale prior to reloading.
      var wasStale = page.freshness != PageFreshnessStatus.fresh;
      if (freshnessChecker != null) {
        final freshMap = await freshnessChecker.checkFreshness(
          <ContextPage>[page],
          pcb: execContext.pcb,
        );
        final latestStatus = freshMap[pageId];
        if (latestStatus != null) {
          wasStale = latestStatus != PageFreshnessStatus.fresh;
        }
      }

      // Dispatch to CleanPageReplayHandler strategy registry ([D-1911]).
      final replayHandler = effectiveHandlers[meta.syscallName];
      if (replayHandler == null) {
        return SyscallResult<Map<String, dynamic>>.failure(
          SyscallError(
            code: SyscallErrorCode.einval,
            reason: 'UNSUPPORTED_PAGEIN_SOURCE',
            message:
                'Clean Page "$pageId" source syscall "${meta.syscallName}" is not supported by sys_mem_pagein.',
            recoverable: true,
          ),
        );
      }

      final replayRes = await replayHandler.replay(
        CleanPageReplayContext(
          pageId: pageId,
          page: page,
          meta: meta,
          execContext: execContext,
          hostFsDriver: hostFsDriver,
          jjDriver: jjDriver,
          skillSyscallDriver: skillSyscallDriver,
        ),
      );
      if (!replayRes.ok) {
        return SyscallResult<Map<String, dynamic>>.failure(replayRes.error!);
      }

      // Shared refresh completion template ([D-1911]).
      final outcome = replayRes.value!;
      if (outcome.staleDetected) {
        wasStale = true;
      }
      page.cleanSource = outcome.updatedMeta;
      page.freshness = PageFreshnessStatus.fresh;
      memory.pageTable.touchPage(pageId, memory.currentTurnNumber);

      return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
        'pageId': pageId,
        'source': outcome.source,
        'sourceTarget': outcome.sourceTarget,
        'syscallName': outcome.syscallName,
        'wasStale': wasStale,
        ...outcome.payloadFields,
      });
    },
  );
}

/// Extracts the skill name from a `sys_skill_read` Clean Page metadata entry.
String? extractSkillNameForPagein(CleanPageSourceMeta meta) {
  final rawReplayName = meta.replayArgs['name'];
  if (rawReplayName is String && rawReplayName.trim().isNotEmpty) {
    return rawReplayName.trim();
  }
  final vPath = meta.virtualPath?.trim();
  if (vPath != null && vPath.startsWith('${VfsNamespace.skillsVirtualRoot}/')) {
    final rest = vPath.substring('${VfsNamespace.skillsVirtualRoot}/'.length);
    final slash = rest.indexOf('/');
    final candidate = slash < 0 ? rest : rest.substring(0, slash);
    if (candidate.trim().isNotEmpty) {
      return candidate.trim();
    }
  }
  return null;
}

CapRight _requiredRightForSource(CleanPageSourceMeta meta) {
  switch (meta.sourceKind) {
    case CleanSourceKind.workspaceFile:
    case CleanSourceKind.skillFile:
      return CapRight.read;
    case CleanSourceKind.vcsSnapshot:
      if (meta.syscallName == 'sys_glob' || meta.syscallName == 'sys_grep') {
        return CapRight.read;
      }
      return CapRight.vcsRead;
  }
}

String _formatSwappedRecords(
  List<DirtySwapRecord> records, {
  SecretRedactor? redactor,
}) {
  String redact(String s) => redactor == null ? s : redactor.redactString(s);
  final buf = StringBuffer();
  for (var i = 0; i < records.length; i++) {
    final r = records[i];
    if (i > 0) {
      buf.writeln();
    }
    buf.write('[${r.pageId} | role=${r.turnType}');
    if (r.toolName != null) {
      buf.write(' | tool=${r.toolName}');
    }
    if (r.canonicalCallId != null) {
      buf.write(' | callId=${r.canonicalCallId}');
    }
    if (r.isError) {
      buf.write(' | isError=true');
    }
    buf.writeln(']');
    if (r.thoughtText != null && r.thoughtText!.trim().isNotEmpty) {
      buf.writeln('thought: ${redact(r.thoughtText!)}');
    }
    if (r.toolCalls.isNotEmpty) {
      final redactedCalls = redactor == null
          ? r.toolCalls
          : redactor.redactJson(r.toolCalls);
      buf.writeln('toolCalls: ${jsonEncode(redactedCalls)}');
    }
    if (r.content.isNotEmpty) {
      buf.writeln(redact(r.content));
    }
    if (r.images.isNotEmpty) {
      for (final img in r.images) {
        buf.writeln(CanonicalIrProjector.formatImageRefStub(img));
      }
    }
  }
  return buf.toString().trimRight();
}
