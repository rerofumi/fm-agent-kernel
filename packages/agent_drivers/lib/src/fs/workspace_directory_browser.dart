import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import '../common/host_path_utils.dart';

/// Directory entry metadata returned by [WorkspaceDirectoryBrowser.browse] ([D-1409]).
final class WorkspaceDirectoryEntry {
  const WorkspaceDirectoryEntry({
    required this.name,
    required this.path,
    required this.isJjRepo,
    required this.isGitRepo,
    required this.hasBotSoul,
  });

  final String name;
  final String path;
  final bool isJjRepo;
  final bool isGitRepo;
  final bool hasBotSoul;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'name': name,
        'path': path,
        'isJjRepo': isJjRepo,
        'isGitRepo': isGitRepo,
        'hasBotSoul': hasBotSoul,
      };
}

/// Result payload of [WorkspaceDirectoryBrowser.browse] ([D-1409]).
final class WorkspaceDirectoryBrowseResult {
  WorkspaceDirectoryBrowseResult({
    required this.currentPath,
    this.parentPath,
    required this.isRootsView,
    required this.currentIsJjRepo,
    required this.currentIsGitRepo,
    required this.currentHasBotSoul,
    required List<WorkspaceDirectoryEntry> entries,
    required this.truncated,
  }) : entries = List<WorkspaceDirectoryEntry>.unmodifiable(entries);

  final String currentPath;
  final String? parentPath;
  final bool isRootsView;
  final bool currentIsJjRepo;
  final bool currentIsGitRepo;
  final bool currentHasBotSoul;
  final List<WorkspaceDirectoryEntry> entries;
  final bool truncated;

  Map<String, dynamic> toJson() => <String, dynamic>{
        'currentPath': currentPath,
        'parentPath': parentPath,
        'isRootsView': isRootsView,
        'currentIsJjRepo': currentIsJjRepo,
        'currentIsGitRepo': currentIsGitRepo,
        'currentHasBotSoul': currentHasBotSoul,
        'entries': entries.map((e) => e.toJson()).toList(growable: false),
        'truncated': truncated,
      };
}

/// Non-recursive local directory browser for workspace/bot-home selection ([D-1409]).
///
/// Guarantees:
/// - `followLinks: false` prevents infinite junction/symlink loops.
/// - Per-entry `FileSystemException` (e.g. permission denied) is safely swallowed.
/// - Windows logical drives (`A:\`..`Z:\`) are enumerated when `directoryPath == '__roots__'`.
final class WorkspaceDirectoryBrowser {
  const WorkspaceDirectoryBrowser._();

  static const String rootsSentinel = '__roots__';
  static const int defaultMaxEntries = 500;

  /// Lists immediate child directories of [directoryPath] (or [fallbackCurrentDir] when omitted).
  static SyscallResult<WorkspaceDirectoryBrowseResult> browse({
    String? directoryPath,
    String? fallbackCurrentDir,
    int maxEntries = defaultMaxEntries,
    bool? isWindowsOverride,
    List<String>? windowsRootsOverride,
  }) {
    final isWindows = isWindowsOverride ?? Platform.isWindows;
    final trimmed = directoryPath?.trim() ?? '';

    if (trimmed == rootsSentinel) {
      return _browseRoots(
        isWindows: isWindows,
        maxEntries: maxEntries,
        windowsRootsOverride: windowsRootsOverride,
      );
    }

    final rawTarget = trimmed.isNotEmpty
        ? trimmed
        : (fallbackCurrentDir != null && fallbackCurrentDir.trim().isNotEmpty
            ? fallbackCurrentDir.trim()
            : Directory.current.path);
    final normPath = HostPathUtils.normalizePath(rawTarget, makeAbsolute: true);

    final FileSystemEntityType entityType;
    try {
      entityType = FileSystemEntity.typeSync(normPath, followLinks: true);
    } on FileSystemException catch (e) {
      return SyscallResult<WorkspaceDirectoryBrowseResult>.failure(
        SyscallError(
          code: SyscallErrorCode.eio,
          reason: 'DIRECTORY_BROWSE_FAILED',
          message: 'Failed to inspect "$normPath": ${e.message}',
          recoverable: true,
        ),
      );
    }

    if (entityType == FileSystemEntityType.notFound) {
      return SyscallResult<WorkspaceDirectoryBrowseResult>.failure(
        SyscallError(
          code: SyscallErrorCode.enoent,
          reason: 'DIRECTORY_NOT_FOUND',
          message: 'Directory "$normPath" does not exist.',
          recoverable: true,
        ),
      );
    }
    if (entityType != FileSystemEntityType.directory) {
      return SyscallResult<WorkspaceDirectoryBrowseResult>.failure(
        SyscallError(
          code: SyscallErrorCode.einval,
          reason: 'NOT_A_DIRECTORY',
          message: 'Path "$normPath" is not a directory.',
          recoverable: true,
        ),
      );
    }

    final currentFlags = _inspectDirectoryFlags(normPath);
    final childEntries = <WorkspaceDirectoryEntry>[];
    var truncated = false;

    List<FileSystemEntity> listed;
    try {
      listed = Directory(normPath).listSync(followLinks: false);
    } on FileSystemException {
      // Permission denied on directory listing: return empty non-crashing list.
      listed = const <FileSystemEntity>[];
    }

    for (final entity in listed) {
      try {
        if (entity is! Directory) {
          continue;
        }
        final childPath = HostPathUtils.normalizePath(entity.path);
        final name = p.basename(childPath);
        if (name.isEmpty) {
          continue;
        }
        final flags = _inspectDirectoryFlags(childPath);
        childEntries.add(
          WorkspaceDirectoryEntry(
            name: name,
            path: childPath,
            isJjRepo: flags.isJjRepo,
            isGitRepo: flags.isGitRepo,
            hasBotSoul: flags.hasBotSoul,
          ),
        );
      } on FileSystemException {
        // Ignore unreadable entries.
      }
    }

    childEntries.sort(_compareEntries);

    final effectiveMax = maxEntries > 0 ? maxEntries : defaultMaxEntries;
    List<WorkspaceDirectoryEntry> finalEntries;
    if (childEntries.length > effectiveMax) {
      truncated = true;
      finalEntries = childEntries.sublist(0, effectiveMax);
    } else {
      finalEntries = childEntries;
    }

    final parentCandidate = p.dirname(normPath);
    final String? parentPath;
    if (HostPathUtils.pathsEqual(parentCandidate, normPath)) {
      parentPath = isWindows ? rootsSentinel : null;
    } else {
      parentPath = parentCandidate;
    }

    return SyscallResult<WorkspaceDirectoryBrowseResult>.success(
      WorkspaceDirectoryBrowseResult(
        currentPath: normPath,
        parentPath: parentPath,
        isRootsView: false,
        currentIsJjRepo: currentFlags.isJjRepo,
        currentIsGitRepo: currentFlags.isGitRepo,
        currentHasBotSoul: currentFlags.hasBotSoul,
        entries: finalEntries,
        truncated: truncated,
      ),
    );
  }

  static SyscallResult<WorkspaceDirectoryBrowseResult> _browseRoots({
    required bool isWindows,
    required int maxEntries,
    List<String>? windowsRootsOverride,
  }) {
    if (!isWindows) {
      return browse(directoryPath: '/', maxEntries: maxEntries, isWindowsOverride: false);
    }

    final candidates = windowsRootsOverride ??
        List<String>.generate(
          26,
          (i) => '${String.fromCharCode(65 + i)}:\\',
          growable: false,
        );

    final entries = <WorkspaceDirectoryEntry>[];
    for (final drive in candidates) {
      try {
        if (!Directory(drive).existsSync()) {
          continue;
        }
        final normDrive = HostPathUtils.normalizePath(drive);
        final flags = _inspectDirectoryFlags(normDrive);
        entries.add(
          WorkspaceDirectoryEntry(
            name: normDrive,
            path: normDrive,
            isJjRepo: flags.isJjRepo,
            isGitRepo: flags.isGitRepo,
            hasBotSoul: flags.hasBotSoul,
          ),
        );
      } on FileSystemException {
        // Ignore unready or restricted drives.
      }
    }

    entries.sort(_compareEntries);
    final effectiveMax = maxEntries > 0 ? maxEntries : defaultMaxEntries;
    final truncated = entries.length > effectiveMax;
    final finalEntries = truncated ? entries.sublist(0, effectiveMax) : entries;

    return SyscallResult<WorkspaceDirectoryBrowseResult>.success(
      WorkspaceDirectoryBrowseResult(
        currentPath: rootsSentinel,
        parentPath: null,
        isRootsView: true,
        currentIsJjRepo: false,
        currentIsGitRepo: false,
        currentHasBotSoul: false,
        entries: finalEntries,
        truncated: truncated,
      ),
    );
  }

  static ({bool isJjRepo, bool isGitRepo, bool hasBotSoul})
      _inspectDirectoryFlags(String dirPath) {
    bool safeExistsDir(String path) {
      try {
        return Directory(path).existsSync();
      } on FileSystemException {
        return false;
      }
    }

    bool safeExistsFile(String path) {
      try {
        return File(path).existsSync();
      } on FileSystemException {
        return false;
      }
    }

    final jjPath = p.join(dirPath, '.jj');
    final gitPath = p.join(dirPath, '.git');
    final soulPath = p.join(dirPath, 'SOUL.md');

    return (
      isJjRepo: safeExistsDir(jjPath),
      isGitRepo: safeExistsDir(gitPath) || safeExistsFile(gitPath),
      hasBotSoul: safeExistsFile(soulPath),
    );
  }

  static int _compareEntries(
    WorkspaceDirectoryEntry a,
    WorkspaceDirectoryEntry b,
  ) {
    if (a.isJjRepo != b.isJjRepo) {
      return a.isJjRepo ? -1 : 1;
    }
    final lowerCmp = a.name.toLowerCase().compareTo(b.name.toLowerCase());
    if (lowerCmp != 0) {
      return lowerCmp;
    }
    return a.name.compareTo(b.name);
  }
}
