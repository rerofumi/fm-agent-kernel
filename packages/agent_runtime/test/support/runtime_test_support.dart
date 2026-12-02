import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

/// Deletes [dir] recursively with exponential backoff retries to tolerate
/// transient Windows file-lock releases (`PathAccessException` /
/// `FileSystemException`) after `jj` or child Isolate exits ([D-1327]).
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

/// Runs `jj describe -m <message>` followed by `jj new -m <nextMessage>`.
void jjDescribeAndNew(
  String dirPath,
  String message, {
  String nextMessage = 'working',
}) {
  mustRunJjSync(dirPath, <String>['describe', '-m', message]);
  mustRunJjSync(dirPath, <String>['new', '-m', nextMessage]);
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
  String prefix = 'fm_runtime_jj_',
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

/// Initializes a Mode B/C Bot Home `jj` repository at [botHomePath] ([D-1327]).
Directory initBotHomeAt(
  String botHomePath, {
  List<String> personas = const <String>[],
  bool initialized = true,
  Map<String, String> extraFiles = const <String, String>{},
  bool initialCommit = true,
  String commitMessage = '[genesis:default] init',
  String userName = 'Test Bot',
  String userEmail = 'bot@example.com',
}) {
  final files = <String, String>{
    if (initialized) ...<String, String>{
      'WORKSPACE.md': '# Workspace\n',
      'SOUL.md': '# Soul\nRoot Lead.\n',
      'AGENTS.md': '# Agents\n',
      'MEMORY.md': '# Memory\n',
    },
    for (final id in personas) ...<String, String>{
      p.join('profiles', id, 'SOUL.md'): '# Soul\nPersona $id\n',
      p.join('profiles', id, 'AGENTS.md'): '# Role\n$id\n',
    },
    ...extraFiles,
  };
  return initJjRepoAt(
    botHomePath,
    initialFiles: files,
    userName: userName,
    userEmail: userEmail,
    initialCommit: initialCommit && files.isNotEmpty,
    initialCommitMessage: commitMessage,
  );
}

/// Creates a temporary Mode B/C Bot Home `jj` repository with automatic
/// [safeDeleteDir] teardown ([D-1327]).
Directory initTempBotHome({
  String prefix = 'fm_bot_home_',
  List<String> personas = const <String>[],
  bool initialized = true,
  Map<String, String> extraFiles = const <String, String>{},
  bool initialCommit = true,
  String commitMessage = '[genesis:default] init',
}) {
  final dir = createTempTestDir(prefix);
  return initBotHomeAt(
    dir.path,
    personas: personas,
    initialized: initialized,
    extraFiles: extraFiles,
    initialCommit: initialCommit,
    commitMessage: commitMessage,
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

/// Scripted or callback-driven fake [LlmDriver] for runtime tests ([D-1327]).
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
