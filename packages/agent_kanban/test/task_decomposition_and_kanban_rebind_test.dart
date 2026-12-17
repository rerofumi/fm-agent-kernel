import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart' hide BoardActorType, BoardCard, BoardCardState, BoardCardStore, BoardIntegrationStatus, CardBudget, PendingInputPrompt;
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void _runJjSync(String dirPath, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $dirPath (${res.exitCode}): ${res.stderr}',
    );
  }
}

void _initJjRepo(
  String dirPath, {
  String initialFile = 'README.md',
  String initialContent = '# Initial\n',
}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP3 Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp3@example.com'],
  );
  final file = File(p.join(dirPath, initialFile));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(initialContent);
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(
  String botHomePath, {
  List<String> subPersonas = const <String>[
    'architect',
    'implementer',
    'reviewer',
  ],
}) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nLead bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nLead\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead Bot"\nicon: "preset:lead"\n',
  );

  for (final name in subPersonas) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync('# Memory\n$name\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._responder);

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) _responder;

  int callCount = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    callCount += 1;
    final events = await _responder(request, cancelToken);
    for (final event in events) {
      if (cancelToken?.isCancelled ?? false) {
        return;
      }
      yield event;
    }
  }
}

List<LlmStreamEvent> _textEvents(List<String> chunks) {
  final full = chunks.join();
  return <LlmStreamEvent>[
    for (final c in chunks) LlmTextDelta(c),
    LlmDoneEvent(
      LlmChatResponse(
        content: full,
        usage: const LlmUsageTelemetry(
          promptTokens: 20,
          completionTokens: 10,
          durationMs: 5,
        ),
      ),
    ),
  ];
}

void main() {
  group('WP-3 TaskDecompositionService (U-02) & batchCreateCards integration ([D-1408])', () {
    late Directory tempRoot;
    late String botHome;
    late String repoDir;
    late BoardCoordinator boardCoordinator;

    setUp(() async {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_decomp_');
      botHome = p.join(tempRoot.path, 'bot_home');
      repoDir = p.join(tempRoot.path, 'repo');
      _initBotHome(
        botHome,
        subPersonas: const <String>['implementer', 'reviewer'],
      );
      _initJjRepo(repoDir, initialFile: 'lib/app.dart', initialContent: 'void main() {}\n');

      boardCoordinator = BoardCoordinator(
        agentHomeDir: botHome,
        defaultTargetWorkspaceDir: repoDir,
        repoLockRegistry: JjRepositoryLockRegistry(),
      );
      await boardCoordinator.restoreAndReconcile();
    });

    tearDown(() async {
      await boardCoordinator.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('preview creates 0 cards, auto-corrects assignee==reviewer, and commits edited subset via batchCreateCards', () async {
      final driver = _ScriptedLlmDriver((req, _) async {
        return _textEvents(const <String>[
          '''
```json
{
  "analysisSummary": "Analyzed lib/app.dart and split into 3 subtasks.",
  "subtasks": [
    {
      "tempId": "sub_1",
      "title": "Add schema validation",
      "description": "Validate payloads",
      "acceptanceCriteria": "Unit tests pass",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "implementer",
      "stackOnTempId": null
    },
    {
      "tempId": "sub_2",
      "title": "Wire API endpoint",
      "description": "Expose handler",
      "acceptanceCriteria": "API returns 200",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "reviewer",
      "stackOnTempId": "sub_1"
    },
    {
      "tempId": "sub_3",
      "title": "Optional polish",
      "description": "Drop me in UI",
      "acceptanceCriteria": "N/A",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "reviewer",
      "stackOnTempId": null
    }
  ]
}
```
''',
        ]);
      });

      final service = TaskDecompositionService(
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      // Missing input fails with EINVAL.
      final missingRes = await service.generateDecompositionPreview(
        targetWorkspaceDir: repoDir,
        agentHomeDir: botHome,
      );
      expect(missingRes.ok, isFalse);
      expect(missingRes.error!.reason, 'MISSING_DECOMPOSITION_INPUT');

      // Generate preview: 0 cards created yet, assignee==reviewer auto-corrected.
      final previewRes = await service.generateDecompositionPreview(
        requirementText: 'Implement validated API endpoint',
        targetWorkspaceDir: repoDir,
        agentHomeDir: botHome,
        originChatContextId: 'chat:direct:default',
      );
      expect(previewRes.ok, isTrue);
      expect(boardCoordinator.cards, isEmpty);

      final preview = previewRes.value!;
      expect(preview.subtasks.length, 3);
      expect(preview.subtasks[0].assigneePersonaId, 'implementer');
      expect(
        preview.subtasks[0].reviewerPersonaId,
        isNot('implementer'),
      );
      expect(preview.subtasks[0].sortOrder, 10);
      expect(preview.subtasks[1].sortOrder, 20);

      // User drops sub_3 and commits sub_1 + sub_2 via batchCreateCards.
      final commitItems = preview.subtasks
          .take(2)
          .map((s) => s.toBatchCreateCardItem(targetWorkspaceDir: repoDir))
          .toList(growable: false);
      final batchRes = await boardCoordinator.batchCreateCards(
        items: commitItems,
        originChatContextId: preview.originChatContextId,
        originPersonaId: 'default',
      );
      expect(batchRes.ok, isTrue);
      expect(batchRes.value!.length, 2);
      expect(boardCoordinator.cards.length, 2);
      expect(batchRes.value![1].parentTaskId, batchRes.value![0].cardId);
    });
  });
}
