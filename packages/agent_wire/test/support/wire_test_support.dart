import 'dart:async';
import 'dart:io';

import 'package:test/test.dart';

/// Deletes [dir] recursively with exponential backoff retries to tolerate
/// transient Windows file-lock releases (`PathAccessException` /
/// `FileSystemException`) after child process or `jj` exits ([D-1327]).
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

/// Bidirectional in-memory byte stream pair for testing NDJSON JSON-RPC peers
/// without spawning real OS processes ([D-1327]).
class InMemoryByteStreamPair {
  final StreamController<List<int>> aToB = StreamController<List<int>>();
  final StreamController<List<int>> bToA = StreamController<List<int>>();

  Stream<List<int>> get clientIn => bToA.stream;
  StreamSink<List<int>> get clientOut => aToB.sink;
  Stream<List<int>> get serverIn => aToB.stream;
  StreamSink<List<int>> get serverOut => bToA.sink;

  Future<void> close() async {
    if (!aToB.isClosed) {
      if (aToB.hasListener) {
        await aToB.close();
      } else {
        unawaited(aToB.close());
      }
    }
    if (!bToA.isClosed) {
      if (bToA.hasListener) {
        await bToA.close();
      } else {
        unawaited(bToA.close());
      }
    }
  }
}
