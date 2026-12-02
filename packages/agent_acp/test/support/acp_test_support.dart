import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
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

/// Walks up to 6 parent directories from [Directory.current] to find the
/// monorepo root containing `pubspec.yaml` and `packages/agent_acp` ([D-1327]).
String resolveRepoRoot() {
  var dir = Directory.current;
  for (var i = 0; i < 6; i++) {
    if (File(p.join(dir.path, 'pubspec.yaml')).existsSync() &&
        Directory(p.join(dir.path, 'packages', 'agent_acp')).existsSync()) {
      return p.normalize(dir.path);
    }
    dir = dir.parent;
  }
  throw StateError(
    'Could not locate repository root from ${Directory.current.path}',
  );
}

/// Bidirectional in-memory byte stream pair for ACP client <-> server
/// [JsonRpcPeer] tests ([D-1327]).
class InMemoryAcpStreamPair {
  final StreamController<List<int>> _c2s = StreamController<List<int>>();
  final StreamController<List<int>> _s2c = StreamController<List<int>>();

  Stream<List<int>> get clientIn => _s2c.stream;
  StreamSink<List<int>> get clientOut => _c2s.sink;
  Stream<List<int>> get serverIn => _c2s.stream;
  StreamSink<List<int>> get serverOut => _s2c.sink;

  Future<void> close() async {
    if (!_c2s.isClosed) {
      if (_c2s.hasListener) {
        await _c2s.close();
      } else {
        unawaited(_c2s.close());
      }
    }
    if (!_s2c.isClosed) {
      if (_s2c.hasListener) {
        await _s2c.close();
      } else {
        unawaited(_s2c.close());
      }
    }
  }
}

/// Runs `jj --no-pager ...` synchronously in [workingDirectory] with
/// non-interactive environment defaults.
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
    environment: environment ?? JjDriver.buildNonInteractiveEnvironment(),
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

/// Creates a temporary colocated `jj` repository with automatic
/// [safeDeleteDir] teardown ([D-1327]).
Directory initTempJjRepo({
  String prefix = 'fm_acp_jj_',
  Map<String, String> initialFiles = const <String, String>{},
  String userName = 'Test User',
  String userEmail = 'test@example.com',
  bool initialCommit = false,
  String initialCommitMessage = 'initial commit',
}) {
  final dir = createTempTestDir(prefix);
  return initJjRepoAt(
    dir.path,
    initialFiles: initialFiles,
    userName: userName,
    userEmail: userEmail,
    initialCommit: initialCommit,
    initialCommitMessage: initialCommitMessage,
  );
}

/// Convenience helper for constructing a deterministic [LlmDoneEvent].
LlmDoneEvent makeLlmDoneEvent({
  String content = '',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
  LlmUsageTelemetry usage = const LlmUsageTelemetry(
    promptTokens: 20,
    completionTokens: 8,
    durationMs: 1,
  ),
  String? finishReason,
}) {
  return LlmDoneEvent(
    LlmChatResponse(
      content: content,
      toolCalls: toolCalls,
      usage: usage,
      finishReason: finishReason ?? (toolCalls.isEmpty ? 'stop' : 'tool_calls'),
    ),
  );
}

/// Scripted or callback-driven fake [LlmDriver] for ACP server tests ([D-1327]).
class ScriptedFakeLlmDriver implements LlmDriver {
  ScriptedFakeLlmDriver({
    this.providerId = LlmProviderId.localOllama,
    List<LlmChatResponse>? responses,
    List<List<LlmStreamEvent>>? eventBatches,
    this.onChat,
    this.errorToThrow,
    this.emitTextDelta = false,
    this.defaultResponseContent = 'ok',
  })  : _responses = responses != null
            ? List<LlmChatResponse>.from(responses)
            : <LlmChatResponse>[],
        _eventBatches = eventBatches != null
            ? List<List<LlmStreamEvent>>.from(eventBatches)
            : <List<LlmStreamEvent>>[];

  @override
  final LlmProviderId providerId;

  final List<LlmChatResponse> _responses;
  final List<List<LlmStreamEvent>> _eventBatches;
  final FutureOr<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  )? onChat;
  Object? errorToThrow;
  final bool emitTextDelta;
  final String defaultResponseContent;

  final List<LlmChatRequest> requests = <LlmChatRequest>[];

  void enqueueResponse(LlmChatResponse response) => _responses.add(response);

  void enqueueEvents(List<LlmStreamEvent> events) => _eventBatches.add(events);

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    requests.add(request);
    if (errorToThrow != null) {
      throw errorToThrow!;
    }
    if (onChat != null) {
      final events = await onChat!(request, cancelToken);
      for (final event in events) {
        yield event;
      }
      return;
    }
    if (_eventBatches.isNotEmpty) {
      final batch = _eventBatches.removeAt(0);
      for (final event in batch) {
        yield event;
      }
      return;
    }
    if (_responses.isNotEmpty) {
      final response = _responses.removeAt(0);
      if (emitTextDelta && response.content.isNotEmpty) {
        yield LlmTextDelta(response.content);
      }
      yield LlmDoneEvent(response);
      return;
    }
    if (emitTextDelta && defaultResponseContent.isNotEmpty) {
      yield LlmTextDelta(defaultResponseContent);
    }
    yield makeLlmDoneEvent(content: defaultResponseContent);
  }
}

/// Fixed [ContextWindowSource] returning a constant [ContextWindowSpec]
/// without HTTP calls ([D-1327]).
class FixedContextWindowSource implements ContextWindowSource {
  const FixedContextWindowSource({
    this.contextWindowTokens = 65536,
    this.source = 'static_test',
    this.isLoadedExact = false,
  });

  const FixedContextWindowSource.exact(
    this.contextWindowTokens, {
    this.source = 'test_static',
  }) : isLoadedExact = true;

  final int contextWindowTokens;
  final String source;
  final bool isLoadedExact;

  @override
  Future<ContextWindowSpec> resolve(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  }) async {
    return ContextWindowSpec(
      contextWindowTokens: contextWindowTokens,
      source: source,
      isLoadedExact: isLoadedExact,
    );
  }
}
