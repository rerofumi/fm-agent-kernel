import 'dart:convert';
import 'dart:io';

/// Callback signature for renaming a staged temporary file into [targetPath].
typedef AtomicRenameFn = Future<void> Function(File tmpFile, String targetPath);

/// Atomic file writer with Windows file-lock retry backoff and guaranteed `.tmp` cleanup ([D-1206]).
final class AtomicFileWriter {
  const AtomicFileWriter._();

  static int _counter = 0;

  /// Default exponential-ish retry backoff schedule (in milliseconds) for transient
  /// Windows file-lock `FileSystemException` failures during `rename`.
  static const List<int> defaultRetryDelaysMs = <int>[15, 40, 80, 150];

  /// Atomically writes UTF-8 (or [encoding]) string [content] to [targetPath].
  static Future<void> writeStringAtomic(
    String targetPath,
    String content, {
    Encoding encoding = utf8,
    bool createParentDirs = true,
    List<int> retryDelaysMs = defaultRetryDelaysMs,
    AtomicRenameFn? renameOverride,
  }) async {
    await _writeAtomicInternal(
      targetPath,
      writeTmp: (tmpFile) => tmpFile.writeAsString(
        content,
        encoding: encoding,
        flush: true,
      ),
      createParentDirs: createParentDirs,
      retryDelaysMs: retryDelaysMs,
      renameOverride: renameOverride,
    );
  }

  /// Atomically writes raw [bytes] to [targetPath].
  static Future<void> writeBytesAtomic(
    String targetPath,
    List<int> bytes, {
    bool createParentDirs = true,
    List<int> retryDelaysMs = defaultRetryDelaysMs,
    AtomicRenameFn? renameOverride,
  }) async {
    await _writeAtomicInternal(
      targetPath,
      writeTmp: (tmpFile) => tmpFile.writeAsBytes(bytes, flush: true),
      createParentDirs: createParentDirs,
      retryDelaysMs: retryDelaysMs,
      renameOverride: renameOverride,
    );
  }

  static Future<void> _writeAtomicInternal(
    String targetPath, {
    required Future<void> Function(File tmpFile) writeTmp,
    required bool createParentDirs,
    required List<int> retryDelaysMs,
    AtomicRenameFn? renameOverride,
  }) async {
    final targetFile = File(targetPath);
    if (createParentDirs) {
      await targetFile.parent.create(recursive: true);
    }

    final seq = ++_counter;
    final tmpPath =
        '$targetPath.tmp.$pid.${DateTime.now().microsecondsSinceEpoch}.$seq';
    final tmpFile = File(tmpPath);
    final renameFn =
        renameOverride ?? (File f, String dest) => f.rename(dest);

    try {
      await writeTmp(tmpFile);
      for (var attempt = 0; attempt <= retryDelaysMs.length; attempt++) {
        try {
          await renameFn(tmpFile, targetPath);
          return;
        } on FileSystemException {
          if (attempt == retryDelaysMs.length) {
            rethrow;
          }
          await Future<void>.delayed(
            Duration(milliseconds: retryDelaysMs[attempt]),
          );
        }
      }
    } catch (_) {
      try {
        if (tmpFile.existsSync()) {
          tmpFile.deleteSync();
        }
      } catch (_) {
        // Best-effort cleanup of temp file.
      }
      rethrow;
    }
  }
}
