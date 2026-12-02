import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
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

/// Walks up to 6 parent directories from [Directory.current] to locate the
/// monorepo root containing `pubspec.yaml` and `packages/agent_workbench` ([D-1327]).
String resolveRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
        Directory(p.join(dir.path, 'packages', 'agent_workbench')).existsSync()) {
      return p.normalize(dir.path);
    }
    dir = dir.parent;
  }
  throw StateError(
    'Could not locate repository root from ${Directory.current.path}',
  );
}

/// Bidirectional in-memory byte stream pair for Pure-Wire workbench tests ([D-1327]).
class InMemoryByteStreamPair {
  final StreamController<List<int>> clientToDaemon =
      StreamController<List<int>>();
  final StreamController<List<int>> daemonToClient =
      StreamController<List<int>>();

  Stream<List<int>> get clientIn => daemonToClient.stream;
  StreamSink<List<int>> get clientOut => clientToDaemon.sink;
  Stream<List<int>> get daemonIn => clientToDaemon.stream;
  StreamSink<List<int>> get daemonOut => daemonToClient.sink;

  Future<void> close() async {
    if (!clientToDaemon.isClosed) {
      if (clientToDaemon.hasListener) {
        await clientToDaemon.close();
      } else {
        unawaited(clientToDaemon.close());
      }
    }
    if (!daemonToClient.isClosed) {
      if (daemonToClient.hasListener) {
        await daemonToClient.close();
      } else {
        unawaited(daemonToClient.close());
      }
    }
  }
}

/// Non-interactive `jj` environment for Pure-Wire workbench tests without
/// importing any engine package (`E3-4`).
Map<String, String> buildNonInteractiveJjEnv() {
  final env = Map<String, String>.from(Platform.environment);
  env['JJ_CONFIG'] = '';
  env['PAGER'] = '';
  return env;
}

/// Runs `jj --no-pager ...` synchronously in [workingDirectory].
ProcessResult runJjSync(
  String workingDirectory,
  List<String> args, {
  Map<String, String>? environment,
  bool includeParentEnvironment = true,
}) {
  return Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: workingDirectory,
    runInShell: false,
    environment: environment ?? buildNonInteractiveJjEnv(),
    includeParentEnvironment: includeParentEnvironment,
  );
}

/// Runs `jj --no-pager ...` and throws [StateError] on non-zero exit code.
ProcessResult mustRunJjSync(
  String workingDirectory,
  List<String> args, {
  Map<String, String>? environment,
  bool includeParentEnvironment = true,
}) {
  final res = runJjSync(
    workingDirectory,
    args,
    environment: environment,
    includeParentEnvironment: includeParentEnvironment,
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $workingDirectory (${res.exitCode}): ${res.stderr}',
    );
  }
  return res;
}

/// Initializes a colocated `jj` repository at [dirPath].
Directory initJjRepoAt(
  String dirPath, {
  Map<String, String> initialFiles = const <String, String>{},
  String userName = 'Test User',
  String userEmail = 'test@example.com',
  bool initialCommit = false,
  String initialCommitMessage = 'initial commit',
}) {
  final dir = Directory(dirPath)..createSync(recursive: true);
  mustRunJjSync(dir.path, const <String>['git', 'init', '--colocate']);
  mustRunJjSync(
    dir.path,
    <String>['config', 'set', '--repo', 'user.name', userName],
  );
  mustRunJjSync(
    dir.path,
    <String>['config', 'set', '--repo', 'user.email', userEmail],
  );
  for (final entry in initialFiles.entries) {
    final file = File(p.join(dir.path, entry.key));
    file.parent.createSync(recursive: true);
    file.writeAsStringSync(entry.value);
  }
  if (initialCommit) {
    mustRunJjSync(dir.path, <String>['commit', '-m', initialCommitMessage]);
  }
  return dir;
}

/// Loopback HTTP JSON client helper for Kanban workbench tests ([D-1327]).
Future<({int status, String body, Map<String, dynamic>? json})>
    loopbackHttpJsonRequest(
  int port,
  String method,
  String path, {
  Map<String, String>? headers,
  Object? jsonBody,
}) async {
  final client = HttpClient();
  try {
    final req = await client.openUrl(
      method,
      Uri.parse('http://127.0.0.1:$port$path'),
    );
    headers?.forEach((k, v) => req.headers.set(k, v));
    if (jsonBody != null) {
      req.headers.contentType = ContentType.json;
      req.write(jsonEncode(jsonBody));
    }
    final res = await req.close();
    final body = await utf8.decoder.bind(res).join();
    Map<String, dynamic>? decoded;
    try {
      final raw = jsonDecode(body);
      if (raw is Map) {
        decoded = Map<String, dynamic>.from(raw);
      }
    } catch (_) {}
    return (status: res.statusCode, body: body, json: decoded);
  } finally {
    client.close(force: true);
  }
}
