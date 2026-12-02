import 'dart:io';

import 'package:test/test.dart';

/// Deletes [dir] recursively with exponential backoff retries to tolerate
/// transient Windows file-lock releases (`PathAccessException` /
/// `FileSystemException`) ([D-1327]).
Future<void> safeDeleteDir(
  Directory dir, {
  int maxAttempts = 6,
  Duration initialDelay = const Duration(milliseconds: 50),
}) async {
  if (!dir.existsSync()) {
    return;
  }
  for (var attempt = 0; attempt < maxAttempts; attempt++) {
    try {
      await dir.delete(recursive: true);
      return;
    } on FileSystemException {
      if (!dir.existsSync()) {
        return;
      }
      if (attempt + 1 < maxAttempts) {
        await Future<void>.delayed(initialDelay * (1 << attempt));
      }
    }
  }
}

/// Creates a system temporary directory with [prefix] and automatically
/// registers [safeDeleteDir] cleanup via [addTearDown].
Directory createTempTestDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() => safeDeleteDir(dir));
  return dir;
}
