import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:crypto/crypto.dart';

import '../fs/host_fs_driver.dart';
import '../jj/jj_cli_runner.dart';
import '../jj/jj_driver.dart';
import 'mem_pagein_syscall.dart';

export 'mem_pagein_media_handler.dart';
export 'mem_pagein_syscall.dart';

/// Non-destructive Clean Page freshness checker using host `FileStat`/`SHA-256`
/// and `jj --ignore-working-copy` `@` `commit_id` ([D-204], [D-208], [D-1911]).
///
/// Guarantees:
/// - Never triggers a `jj` working-copy snapshot or advances `jj op log`.
/// - Detects unsnapshotted external edits via `FileStat` + `SHA-256` (zero false negatives).
/// - Keeps unaffected files `fresh` even when an unrelated file changes `@` `commit_id` (zero false positives).
class WorkspacePageFreshnessChecker implements PageFreshnessChecker {
  WorkspacePageFreshnessChecker({
    required this.namespace,
    this.jjDriver,
    CurrentCommitIdProvider? currentCommitIdProvider,
    this.jjExecutable = 'jj',
  }) : _currentCommitIdProvider = currentCommitIdProvider;

  final VfsNamespace namespace;
  final JjDriver? jjDriver;
  final CurrentCommitIdProvider? _currentCommitIdProvider;
  final String jjExecutable;

  @override
  Future<Map<String, PageFreshnessStatus>> checkFreshness(
    Iterable<ContextPage> cleanPages, {
    ProcessControlBlock? pcb,
  }) async {
    final pages = cleanPages.where((p) => p.isClean).toList(growable: false);
    if (pages.isEmpty) {
      return const <String, PageFreshnessStatus>{};
    }

    final effectiveNamespace = pcb?.namespace ?? namespace;
    String? cachedCommitId;
    var queriedCommitId = false;

    Future<String?> getCurrentCommitIdOnce() async {
      if (!queriedCommitId) {
        queriedCommitId = true;
        cachedCommitId = await _resolveCurrentCommitIdNonDestructive(pcb: pcb);
      }
      return cachedCommitId;
    }

    final result = <String, PageFreshnessStatus>{};
    for (final page in pages) {
      final meta = page.cleanSource!;
      switch (meta.sourceKind) {
        case CleanSourceKind.workspaceFile:
        case CleanSourceKind.skillFile:
          result[page.pageId] = await _checkFileFreshness(
            meta,
            effectiveNamespace: effectiveNamespace,
          );
        case CleanSourceKind.vcsSnapshot:
          final currentCommitId = await getCurrentCommitIdOnce();
          if (currentCommitId == null ||
              meta.readCommitId == null ||
              meta.readCommitId!.isEmpty) {
            result[page.pageId] = PageFreshnessStatus.stale;
          } else {
            result[page.pageId] = currentCommitId == meta.readCommitId
                ? PageFreshnessStatus.fresh
                : PageFreshnessStatus.stale;
          }
      }
    }
    return result;
  }

  Future<PageFreshnessStatus> _checkFileFreshness(
    CleanPageSourceMeta meta, {
    VfsNamespace? effectiveNamespace,
  }) async {
    final ns = effectiveNamespace ?? namespace;

    // Run-local snapshot freshness check for `sys_skill_read` ([D-806] §5.4):
    // compare against the mounted manifest's load-time `snapshotSha256` so mid-run
    // host edits or deletions do not falsely mark a pinned snapshot page STALE/DELETED.
    if (meta.syscallName == 'sys_skill_read') {
      final skillName = extractSkillNameForPagein(meta);
      final manifest =
          skillName == null ? null : ns.skillsMount?.lookup(skillName);
      if (manifest != null && manifest.snapshotSha256 != null) {
        return manifest.snapshotSha256 == meta.readSha256
            ? PageFreshnessStatus.fresh
            : PageFreshnessStatus.stale;
      }
    }

    final virtualPath = meta.virtualPath;
    if (virtualPath == null || virtualPath.trim().isEmpty) {
      return PageFreshnessStatus.stale;
    }

    final resolvedRes = ns.resolveVirtualPath(
      virtualPath,
      allowRoot: false,
      checkProtected: true,
      checkSymlinks: true,
    );
    if (!resolvedRes.ok) {
      return PageFreshnessStatus.stale;
    }
    final hostPath = resolvedRes.value!.hostPath;

    final stat = await FileStat.stat(hostPath);
    if (stat.type == FileSystemEntityType.notFound) {
      return PageFreshnessStatus.deleted;
    }
    if (stat.type != FileSystemEntityType.file) {
      return PageFreshnessStatus.stale;
    }

    // Fast path: skip SHA-256 recomputation when both (modifiedUtc, size) match exactly ([D-204], [D-208]).
    if (meta.readModifiedUtc != null &&
        meta.readByteLength != null &&
        stat.size == meta.readByteLength &&
        stat.modified.toUtc().isAtSameMomentAs(meta.readModifiedUtc!.toUtc())) {
      return PageFreshnessStatus.fresh;
    }

    try {
      final bytes = await File(hostPath).readAsBytes();
      final currentSha = sha256.convert(bytes).toString();
      return currentSha == meta.readSha256
          ? PageFreshnessStatus.fresh
          : PageFreshnessStatus.stale;
    } on FileSystemException {
      return PageFreshnessStatus.deleted;
    }
  }

  Future<String?> _resolveCurrentCommitIdNonDestructive({
    ProcessControlBlock? pcb,
  }) async {
    if (pcb != null && pcb.hasIsolatedJjWorkspace) {
      if (jjDriver != null) {
        return jjDriver!.getCurrentCommitIdForPcb(pcb);
      }
      final cli = JjCliRunner(
        jjExecutable: jjExecutable,
        defaultWorkingDirectory: namespace.workspaceHostRoot,
      );
      return cli.readCurrentCommitId(repositoryPath: pcb.jjWorkspaceRoot);
    }
    if (_currentCommitIdProvider != null) {
      try {
        final id = await _currentCommitIdProvider();
        final trimmed = id?.trim();
        return (trimmed == null || trimmed.isEmpty) ? null : trimmed;
      } catch (_) {
        return null;
      }
    }
    if (jjDriver != null) {
      return jjDriver!.getCurrentCommitIdNonDestructive();
    }
    // Fallback direct non-destructive `jj` invocation via lock-free JjCliRunner ([D-1307]).
    final cli = JjCliRunner(
      jjExecutable: jjExecutable,
      defaultWorkingDirectory: namespace.workspaceHostRoot,
    );
    return cli.readCurrentCommitId();
  }
}
