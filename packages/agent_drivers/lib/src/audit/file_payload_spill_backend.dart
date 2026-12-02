import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;

import 'file_audit_log_sink.dart';

/// Host filesystem [PayloadSpillBackend] persisting truncated syscall payloads under
/// `<workspaceHostRoot>/.agent_os/io_spill/<safeSessionId>/` ([D-006], [D-1321]).
///
/// Guarantees:
/// - Ensures `.agent_os/.gitignore` (`*\n`) lazily on first spill and caches the flag.
/// - Defensively sanitizes `sessionId`, `syscallName`, and `fieldSuffix` via
///   [sanitizeSinglePathSegment] to prevent path traversal ([D-1204], [D-1321]).
final class FilePayloadSpillBackend implements PayloadSpillBackend {
  FilePayloadSpillBackend({required this.workspaceHostRoot});

  final String workspaceHostRoot;
  bool _gitignoreEnsured = false;

  /// Whether `.agent_os/.gitignore` has already been ensured by this backend instance.
  bool get gitignoreEnsured => _gitignoreEnsured;

  void _ensureGitignoreOnce() {
    if (_gitignoreEnsured) {
      return;
    }
    ensureAgentOsGitignoreSync(workspaceHostRoot);
    _gitignoreEnsured = true;
  }

  @override
  String? writeSpillSync({
    required String syscallName,
    required String fieldSuffix,
    required String content,
    String sessionId = '_',
    int syscallSeq = 0,
  }) {
    if (workspaceHostRoot.trim().isEmpty) {
      return null;
    }
    final safeSession = sanitizeSinglePathSegment(sessionId, fallback: '_');
    final safeSyscall =
        sanitizeSinglePathSegment(syscallName, fallback: 'syscall');
    final safeSuffix = fieldSuffix.trim().isEmpty
        ? ''
        : '_${sanitizeSinglePathSegment(fieldSuffix, fallback: 'field')}';
    final fileName = '${syscallSeq}_$safeSyscall$safeSuffix.txt';
    final virtualSpillPath =
        '/workspace/.agent_os/io_spill/$safeSession/$fileName';

    _ensureGitignoreOnce();
    final spillDir = Directory(
      p.join(workspaceHostRoot, '.agent_os', 'io_spill', safeSession),
    );
    if (!spillDir.existsSync()) {
      spillDir.createSync(recursive: true);
    }
    final spillFile = File(p.join(spillDir.path, fileName));
    spillFile.writeAsStringSync(content, flush: true);
    return virtualSpillPath;
  }
}
