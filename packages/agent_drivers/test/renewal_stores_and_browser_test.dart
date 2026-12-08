import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Directory _createTempDir(String prefix) {
  final dir = Directory.systemTemp.createTempSync(prefix);
  addTearDown(() {
    if (dir.existsSync()) {
      dir.deleteSync(recursive: true);
    }
  });
  return dir;
}

void main() {
  group('[D-1401] BoardCardMarkdownCodec & BoardCardStore backward compat', () {
    test('encodes/decodes sortOrder and chat origin metadata with redaction',
        () async {
      final homeDir = _createTempDir('fm_wp1_board_md_');
      final store = BoardCardStore(agentHomeDir: homeDir.path);

      final card1 = BoardCard(
        cardId: 'card_01',
        title: 'First card with sk-1234567890abcdef1234567890abcdef',
        state: BoardCardState.ready,
        targetWorkspaceDir: homeDir.path,
        workspaceRoot: p.join(homeDir.path, '.agent_os', 'ws', 'card_01'),
        sortOrder: 20,
        originChatContextId: 'chat:direct:architect',
        originPersonaId: 'architect',
        decomposedFromCardId: 'card_epic',
        createdAtUtc: '2026-12-08T01:00:00.000Z',
      );
      final card2 = BoardCard(
        cardId: 'card_02',
        title: 'Higher priority card',
        state: BoardCardState.ready,
        targetWorkspaceDir: homeDir.path,
        workspaceRoot: p.join(homeDir.path, '.agent_os', 'ws', 'card_02'),
        sortOrder: 10,
        createdAtUtc: '2026-12-08T02:00:00.000Z',
      );

      expect((await store.save(card1)).ok, isTrue);
      expect((await store.save(card2)).ok, isTrue);

      final rawMd = File(store.cardFilePath('card_01')).readAsStringSync();
      expect(rawMd, isNot(contains('sk-1234567890abcdef1234567890abcdef')));
      expect(rawMd, contains('sortOrder: 20'));
      expect(rawMd, contains('originChatContextId: "chat:direct:architect"'));

      final loaded = await store.loadAll();
      expect(loaded.map((c) => c.cardId).toList(), <String>['card_02', 'card_01']);
      expect(loaded.last.originChatContextId, 'chat:direct:architect');
      expect(loaded.last.originPersonaId, 'architect');
      expect(loaded.last.decomposedFromCardId, 'card_epic');
    });

    test('loads legacy card.md and Mode A .json missing sortOrder deterministically',
        () async {
      final homeDir = _createTempDir('fm_wp1_legacy_md_');
      final botStore = BoardCardStore(agentHomeDir: homeDir.path);

      // Legacy card.md without sortOrder / origin* / decomposedFromCardId.
      final legacyDir = Directory(p.join(botStore.cardsRootDir, 'legacy_01'))
        ..createSync(recursive: true);
      File(p.join(legacyDir.path, 'card.md')).writeAsStringSync('''
---
schemaVersion: 1
cardId: "legacy_01"
title: "Legacy Markdown Card"
state: ready
parentTaskId: null
targetWorkspaceDir: "C:\\\\repo"
workspaceName: "ws-card-legacy_01"
workspaceRoot: "C:\\\\repo\\\\.agent_os\\\\ws\\\\card_legacy_01"
baseChangeId: ""
workingChangeId: ""
commitId: ""
lastSyncedOpId: null
hasConflicts: false
conflictedFiles: []
assigneePersonaId: null
reviewerPersonaId: null
implementedByPersonaIds: []
assignedModel: null
assigned_reasoning_effort: null
reworkCount: 0
maxReworks: 3
replanCount: 0
maxReplans: 2
budget:
  maxTotalTokens: null
  maxUncachedPromptTokens: null
  maxCostMicroUsd: null
  consumedTotalTokens: 0
  consumedUncachedPromptTokens: 0
  consumedCostMicroUsd: 0
pendingInput: null
diagnosticReason: null
createdAtUtc: "2026-12-08T01:00:00.000Z"
updatedAtUtc: "2026-12-08T01:00:00.000Z"
---
## Description

<!-- fm-section:description -->
Legacy body
<!-- /fm-section:description -->
''');

      final loadedMd = await botStore.loadAll();
      expect(loadedMd, hasLength(1));
      expect(loadedMd.first.cardId, 'legacy_01');
      expect(loadedMd.first.sortOrder, 0);
      expect(loadedMd.first.originChatContextId, isNull);
      expect(loadedMd.first.resolveColumn(), BoardColumnKind.ready);

      // Legacy Mode A .json without sortOrder.
      final repoDir = _createTempDir('fm_wp1_legacy_json_');
      final modeAStore = BoardCardStore(targetWorkspaceDir: repoDir.path);
      Directory(modeAStore.cardsRootDir).createSync(recursive: true);
      File(modeAStore.cardFilePath('legacy_a')).writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'cardId': 'legacy_a',
          'title': 'Legacy Mode A Card',
          'state': 'todo',
          'targetWorkspaceDir': repoDir.path,
          'workspaceRoot': p.join(repoDir.path, '.agent_os', 'ws', 'card_a'),
          'createdAtUtc': '2026-12-08T01:00:00.000Z',
        }),
      );
      final loadedModeA = await modeAStore.loadAll();
      expect(loadedModeA, hasLength(1));
      expect(loadedModeA.first.sortOrder, 0);
      expect(loadedModeA.first.state, BoardCardState.backlog);
      expect(loadedModeA.first.resolveColumn(), BoardColumnKind.backlog);
    });
  });

  group('[D-1404] SharedBoardStore', () {
    test('saves, lists by updatedAtUtc desc, tracks active board, redacts secrets, and rejects traversal',
        () async {
      final homeDir = _createTempDir('fm_wp1_shared_board_');
      final store = SharedBoardStore(agentHomeDir: homeDir.path);

      // Empty state.
      expect(await store.listAll(), isEmpty);
      expect(await store.getActiveBoardId(), isNull);

      // Traversal rejection.
      final badSave = await store.save(
        const SharedBoardDocument(
          boardId: '../SOUL',
          title: 'Bad',
          createdAtUtc: '2026-12-08T01:00:00.000Z',
        ),
      );
      expect(badSave.ok, isFalse);
      expect(badSave.error!.code, SyscallErrorCode.einval);
      expect(badSave.error!.reason, 'INVALID_SHARED_BOARD_ID');

      // Save two boards (CRLF normalized to LF + secret redacted).
      final save1 = await store.save(
        const SharedBoardDocument(
          boardId: 'board_older',
          title: 'Older Board',
          contentMarkdown: 'Line 1\r\nToken sk-1234567890abcdef1234567890abcdef',
          createdAtUtc: '2026-12-08T01:00:00.000Z',
          updatedAtUtc: '2026-12-08T01:00:00.000Z',
          lastEditedByActorType: 'human',
          lastEditedById: 'human',
        ),
      );
      expect(save1.ok, isTrue);
      expect(save1.value!.contentMarkdown, isNot(contains('\r')));
      expect(
        save1.value!.contentMarkdown,
        isNot(contains('sk-1234567890abcdef1234567890abcdef')),
      );

      final save2 = await store.save(
        const SharedBoardDocument(
          boardId: 'board_newer',
          title: 'Newer Board',
          contentMarkdown: '# Notes\n- item 1',
          createdAtUtc: '2026-12-08T01:00:00.000Z',
          updatedAtUtc: '2026-12-08T03:00:00.000Z',
          lastEditedByActorType: 'bot',
          lastEditedById: 'architect',
        ),
      );
      expect(save2.ok, isTrue);

      final all = await store.listAll();
      expect(all.map((b) => b.boardId).toList(), <String>[
        'board_newer',
        'board_older',
      ]);

      // Default active falls back to most recently updated board.
      expect(await store.getActiveBoardId(), 'board_newer');

      // Explicit activation.
      final setRes = await store.setActiveBoardId('board_older');
      expect(setRes.ok, isTrue);
      expect(await store.getActiveBoardId(), 'board_older');

      // Missing board activation returns ENOENT.
      final missingSet = await store.setActiveBoardId('missing_board');
      expect(missingSet.ok, isFalse);
      expect(missingSet.error!.code, SyscallErrorCode.enoent);

      // Deleting active board falls back to remaining board.
      final delRes = await store.delete('board_older');
      expect(delRes.ok, isTrue);
      expect(delRes.value, isTrue);
      expect(await store.getActiveBoardId(), 'board_newer');

      // Deleting last board sets active to null.
      expect((await store.delete('board_newer')).ok, isTrue);
      expect(await store.getActiveBoardId(), isNull);
    });
  });

  group('[D-1405] PersonaContextLoader.icon & PersonaProfileWriter', () {
    test('validateIcon enforces preset, safe short badge, and <=64KiB raster Data URI only',
        () {
      expect(PersonaProfileWriter.validateIcon(null).value, isNull);
      expect(PersonaProfileWriter.validateIcon('   ').value, isNull);
      expect(
        PersonaProfileWriter.validateIcon('preset:architect').value,
        'preset:architect',
      );
      expect(PersonaProfileWriter.validateIcon('AR').value, 'AR');

      const validPngDataUri =
          'data:image/png;base64,iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8z8BQDwAEhQGAhKmMIQAAAABJRU5ErkJggg==';
      expect(
        PersonaProfileWriter.validateIcon(validPngDataUri).value,
        validPngDataUri,
      );

      // Reject SVG Data URI.
      final svgRes = PersonaProfileWriter.validateIcon(
        'data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=',
      );
      expect(svgRes.ok, isFalse);
      expect(svgRes.error!.reason, 'INVALID_PERSONA_ICON');

      // Reject external URL.
      final urlRes = PersonaProfileWriter.validateIcon(
        'https://example.com/icon.png',
      );
      expect(urlRes.ok, isFalse);
      expect(urlRes.error!.reason, 'INVALID_PERSONA_ICON');

      // Reject HTML tag characters.
      final htmlRes = PersonaProfileWriter.validateIcon('<b>');
      expect(htmlRes.ok, isFalse);
      expect(htmlRes.error!.reason, 'INVALID_PERSONA_ICON');

      // Reject oversized Data URI (> 87,384 chars).
      final hugeDataUri =
          'data:image/png;base64,${'A' * (PersonaProfileWriter.maxIconDataUriLength + 10)}';
      final hugeRes = PersonaProfileWriter.validateIcon(hugeDataUri);
      expect(hugeRes.ok, isFalse);
      expect(hugeRes.error!.reason, 'INVALID_PERSONA_ICON');
    });

    test('writes normalized profile.yaml, loads icon via PersonaContextLoader, and archives persona safely',
        () async {
      final homeDir = _createTempDir('fm_wp1_persona_writer_');
      final writer = PersonaProfileWriter();

      final writeRes = await writer.writeProfileFiles(
        agentHomeDir: homeDir.path,
        personaId: 'architect',
        manifest: PersonaManifest(
          personaId: 'architect',
          displayName: 'Lead Architect',
          icon: 'preset:architect',
          preferredModel: 'local-ollama/gemma4:12b',
          preferredReasoningEffort: ReasoningEffort.medium,
          temperature: 0.4,
        ),
        soulMd: '# Architect\r\nDesigns clean systems.',
        agentsMd: '# Agents\nFollow rules.',
        memoryMd: '# Memory\nInitial notes.',
        workspaceMd: '# Shared Workspace\nCommon rules.',
        ensureSkillsDir: true,
      );
      expect(writeRes.ok, isTrue);

      final roots = ExecutionRoots(
        agentHomeDir: homeDir.path,
        personaId: 'architect',
        personaDir: p.join(homeDir.path, 'profiles', 'architect'),
        targetWorkspaceDir: homeDir.path,
        isTargetDerivedFromAgentHome: true,
      );
      final loaded = const PersonaContextLoader().load(roots);
      expect(loaded.ok, isTrue);
      expect(loaded.value!.manifest!.displayName, 'Lead Architect');
      expect(loaded.value!.manifest!.icon, 'preset:architect');
      expect(loaded.value!.manifest!.fieldSources['icon'], 'profile.yaml');
      expect(loaded.value!.manifest!.temperature, 0.4);
      expect(loaded.value!.hasSoulMd, isTrue);

      // Archiving default persona is forbidden.
      final delDefault = await writer.archivePersonaDirectory(
        agentHomeDir: homeDir.path,
        personaId: 'default',
      );
      expect(delDefault.ok, isFalse);
      expect(delDefault.error!.reason, 'CANNOT_DELETE_DEFAULT_PERSONA');

      // Archiving sub-persona moves it under .agent_os/archived_profiles/.
      final archiveRes = await writer.archivePersonaDirectory(
        agentHomeDir: homeDir.path,
        personaId: 'architect',
      );
      expect(archiveRes.ok, isTrue);
      expect(
        Directory(p.join(homeDir.path, 'profiles', 'architect')).existsSync(),
        isFalse,
      );
      expect(Directory(archiveRes.value!).existsSync(), isTrue);
      expect(
        File(p.join(homeDir.path, '.agent_os', '.gitignore')).existsSync(),
        isTrue,
      );
    });
  });

  group('[D-1406] ChatTimelineStore', () {
    test('resolveStreamContextId guarantees non-chat isolation and Mode A normalization',
        () {
      // Non-chat isolation -> always null.
      expect(
        ChatTimelineStore.resolveStreamContextId(
          isBotMode: true,
          personaId: 'architect',
          contextId: 'chat:direct:architect',
          hasTaskId: true,
        ),
        isNull,
      );
      for (final nonChat in const <String>[
        'card:card_01',
        'retro:job_01',
        'consult:ask_01',
        'task:task_01',
      ]) {
        expect(
          ChatTimelineStore.resolveStreamContextId(
            isBotMode: true,
            personaId: 'default',
            contextId: nonChat,
          ),
          isNull,
          reason: '$nonChat must return null',
        );
        expect(
          ChatTimelineStore.resolveStreamContextId(
            isBotMode: false,
            personaId: 'mode_a',
            contextId: nonChat,
          ),
          isNull,
          reason: '$nonChat in Mode A must return null',
        );
      }

      // Mode A unified normalization -> chat:direct:mode_a.
      for (final modeACtx in const <String>[
        'session:sess_123',
        'chat:main',
        'chat:direct:mode_a',
        '',
      ]) {
        expect(
          ChatTimelineStore.resolveStreamContextId(
            isBotMode: false,
            personaId: 'mode_a',
            contextId: modeACtx,
          ),
          'chat:direct:mode_a',
        );
      }

      // Mode B/C group and direct normalization.
      expect(
        ChatTimelineStore.resolveStreamContextId(
          isBotMode: true,
          personaId: 'architect',
          contextId: 'chat:group',
        ),
        'chat:group',
      );
      expect(
        ChatTimelineStore.resolveStreamContextId(
          isBotMode: true,
          personaId: 'default',
          contextId: 'chat:direct:architect',
        ),
        'chat:direct:architect',
      );
      expect(
        ChatTimelineStore.resolveStreamContextId(
          isBotMode: true,
          personaId: 'reviewer',
          contextId: 'chat:main',
        ),
        'chat:direct:reviewer',
      );
      expect(
        ChatTimelineStore.resolveStreamContextId(
          isBotMode: true,
          personaId: '',
          contextId: 'session:sess_99',
        ),
        'chat:direct:default',
      );
    });

    test('appends redacted JSONL entries, skips corrupted lines, and respects limit',
        () async {
      final rootDir = _createTempDir('fm_wp1_timeline_');
      final store = ChatTimelineStore(stateRootDir: rootDir.path);

      // Concurrent appends on the same stream.
      await Future.wait(<Future<ChatTimelineEntry>>[
        for (var i = 0; i < 5; i++)
          store.append(
            ChatTimelineEntry(
              entryId: 'e_$i',
              streamContextId: 'chat:direct:mode_a',
              kind: ChatTimelineEntryKind.userMessage,
              timestampUtc: '2026-12-08T01:00:0$i.000Z',
              text: 'Message $i secret=sk-1234567890abcdef1234567890abcdef',
              metadata: const <String, dynamic>{'seq': 1},
            ),
          ),
      ]);

      // Inject a corrupted JSON line directly into the JSONL file.
      final jsonlFile = File(store.streamFilePath('chat:direct:mode_a'));
      expect(jsonlFile.existsSync(), isTrue);
      jsonlFile.writeAsStringSync(
        '{not-valid-json\n',
        mode: FileMode.append,
        flush: true,
      );

      final corruptedLines = <int>[];
      final recent = await store.loadRecent(
        'chat:direct:mode_a',
        limit: 3,
        onCorruptedLine: (lineNo, _) => corruptedLines.add(lineNo),
      );
      expect(corruptedLines, hasLength(1));
      expect(recent, hasLength(3));
      for (final entry in recent) {
        expect(
          entry.text,
          isNot(contains('sk-1234567890abcdef1234567890abcdef')),
        );
      }
      expect(
        File(p.join(rootDir.path, '.agent_os', '.gitignore')).existsSync(),
        isTrue,
      );
    });
  });

  group('[D-1409] WorkspaceDirectoryBrowser', () {
    test('lists subdirectories with .jj priority, detects flags, and handles errors',
        () {
      final root = _createTempDir('fm_wp1_browser_');
      final alphaDir = Directory(p.join(root.path, 'alpha_plain'))..createSync();
      final zetaJjDir = Directory(p.join(root.path, 'zeta_jj'))..createSync();
      Directory(p.join(zetaJjDir.path, '.jj')).createSync();
      Directory(p.join(zetaJjDir.path, '.git')).createSync();
      File(p.join(zetaJjDir.path, 'SOUL.md')).writeAsStringSync('# Soul\n');
      final regularFile = File(p.join(root.path, 'readme.txt'))
        ..writeAsStringSync('hello');

      final res = WorkspaceDirectoryBrowser.browse(directoryPath: root.path);
      expect(res.ok, isTrue);
      final data = res.value!;
      expect(data.isRootsView, isFalse);
      expect(data.entries, hasLength(2));
      // .jj repo must be sorted ahead of plain directory.
      expect(data.entries.first.name, 'zeta_jj');
      expect(data.entries.first.isJjRepo, isTrue);
      expect(data.entries.first.isGitRepo, isTrue);
      expect(data.entries.first.hasBotSoul, isTrue);
      expect(data.entries.last.name, 'alpha_plain');
      expect(data.entries.last.isJjRepo, isFalse);
      expect(alphaDir.existsSync(), isTrue);

      // Missing directory -> ENOENT.
      final missingRes = WorkspaceDirectoryBrowser.browse(
        directoryPath: p.join(root.path, 'does_not_exist'),
      );
      expect(missingRes.ok, isFalse);
      expect(missingRes.error!.code, SyscallErrorCode.enoent);
      expect(missingRes.error!.reason, 'DIRECTORY_NOT_FOUND');

      // File path -> EINVAL.
      final fileRes = WorkspaceDirectoryBrowser.browse(
        directoryPath: regularFile.path,
      );
      expect(fileRes.ok, isFalse);
      expect(fileRes.error!.code, SyscallErrorCode.einval);
      expect(fileRes.error!.reason, 'NOT_A_DIRECTORY');

      // Windows __roots__ enumeration.
      final rootsRes = WorkspaceDirectoryBrowser.browse(
        directoryPath: WorkspaceDirectoryBrowser.rootsSentinel,
        isWindowsOverride: true,
        windowsRootsOverride: <String>[root.path],
      );
      expect(rootsRes.ok, isTrue);
      expect(rootsRes.value!.isRootsView, isTrue);
      expect(rootsRes.value!.entries, hasLength(1));
    });
  });
}
