import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

/// Ensures `<workspaceHostRoot>/.agent_os/.gitignore` exists with `*\n` ([D-003], [D-1321]).
void ensureAgentOsGitignoreSync(String workspaceHostRoot) {
  final agentOsDir = Directory(p.join(workspaceHostRoot, '.agent_os'));
  if (!agentOsDir.existsSync()) {
    agentOsDir.createSync(recursive: true);
  }
  final gitignoreFile = File(p.join(agentOsDir.path, '.gitignore'));
  const expectedContent = '*\n';
  if (!gitignoreFile.existsSync() ||
      gitignoreFile.readAsStringSync() != expectedContent) {
    gitignoreFile.writeAsStringSync(expectedContent, flush: true);
  }
}

/// Host filesystem [AuditLogSink] writing JSONL audit records to
/// `<workspaceHostRoot>/.agent_os/logs/<safeSessionId>/<safeFileName>` ([D-1321]).
///
/// Guarantees:
/// - Creates `.agent_os/.gitignore` (`*\n`) lazily on first write and caches
///   the flag to avoid repeated synchronous filesystem checks ([D-1203], [D-1321]).
/// - Defensively sanitizes both `sessionId` and `fileName` via
///   [sanitizeSinglePathSegment] so callers cannot escape `.agent_os/logs/` ([D-1204]).
final class FileAuditLogSink implements AuditLogSink {
  FileAuditLogSink({
    required this.workspaceHostRoot,
    Future<void> Function(String filePath, String line)? writeLineOverride,
  }) : _writeLineOverride = writeLineOverride;

  final String workspaceHostRoot;
  final Future<void> Function(String filePath, String line)? _writeLineOverride;

  bool _gitignoreEnsured = false;

  /// Whether `.agent_os/.gitignore` has already been ensured by this sink instance.
  bool get gitignoreEnsured => _gitignoreEnsured;

  void _ensureGitignoreOnce() {
    if (_gitignoreEnsured) {
      return;
    }
    ensureAgentOsGitignoreSync(workspaceHostRoot);
    _gitignoreEnsured = true;
  }

  @override
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  }) async {
    _ensureGitignoreOnce();
    final safeSession = sanitizeSinglePathSegment(sessionId, fallback: '_');
    final safeFileName = sanitizeSinglePathSegment(fileName, fallback: 'audit.jsonl');
    final sessionDir = Directory(
      p.join(workspaceHostRoot, '.agent_os', 'logs', safeSession),
    );
    if (!sessionDir.existsSync()) {
      await sessionDir.create(recursive: true);
    }
    final filePath = p.join(sessionDir.path, safeFileName);
    final override = _writeLineOverride;
    if (override != null) {
      await override(filePath, encodedJsonLine);
      return;
    }
    final file = File(filePath);
    await file.writeAsString(
      '$encodedJsonLine\n',
      mode: FileMode.append,
      encoding: utf8,
      flush: true,
    );
  }

  @override
  Future<void> flush() => Future<void>.value();
}
