import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

const Set<String> _allowedUpdateKeys = <String>{
  'sessionUpdate',
  'content',
  'toolCallId',
  'title',
  'kind',
  'status',
  'locations',
  'used',
  'size',
  'cost',
  'configOptions',
  'entries',
  '_meta',
};

Directory _initBotHome(
  String prefix, {
  List<String> subPersonas = const <String>['architect', 'implementer', 'reviewer'],
}) {
  final botHome = initTempJjRepo(
    prefix: prefix,
    initialFiles: <String, String>{
      'SOUL.md': '# Default Lead\nLead orchestrator.\n',
      'AGENTS.md': '# Agents\nCoordinate team tasks.\n',
      'MEMORY.md': '# Memory\n',
      'WORKSPACE.md': '# Workspace\nShared conventions.\n',
      'profile.yaml': 'display_name: Lead\nicon: preset:lead\n',
      for (final id in subPersonas) ...<String, String>{
        'profiles/$id/SOUL.md': '# $id\nSpecialist $id.\n',
        'profiles/$id/AGENTS.md': '# $id Rules\n',
        'profiles/$id/MEMORY.md': '# $id Memory\n',
        'profiles/$id/profile.yaml': 'display_name: $id\n',
      },
    },
    initialCommit: true,
    initialCommitMessage: 'seed bot home',
  );
  return botHome;
}

ModelPolicy _testAllowLocalPolicy() => ModelPolicy(
      config: ModelsConfig.defaults(),
      envLoader: LlmEnvLoader(processEnvironment: const <String, String>{}),
    );

/// Synthesizes Kanban display descriptors exactly as `AcpServer` does when
/// mounting a service ([D-2010]): each `syscallDisplayDescriptors` entry is
/// copied 1:1 into an [AcpSyscallDescriptor] keyed by name.
Map<String, AcpSyscallDescriptor> _kanbanExtraSyscallDescriptors() {
  return <String, AcpSyscallDescriptor>{
    for (final descriptor
        in kanban.KanbanSystemService().syscallDisplayDescriptors)
      descriptor.name: AcpSyscallDescriptor(
        name: descriptor.name,
        kind: descriptor.kind,
        formatTitle: descriptor.formatTitle,
        isSubprocess: descriptor.isSubprocess,
        buildResultContent: descriptor.buildResultContent,
      ),
  };
}

/// Builds a display-only [AcpEventMapper] (`mapToolKind`/`formatToolTitle`
/// never emit), reusing the in-memory peer pair from `acp_test_support`.
AcpEventMapper _buildTestMapper({
  Map<String, AcpSyscallDescriptor> extraSyscallDescriptors =
      const <String, AcpSyscallDescriptor>{},
}) {
  final pair = InMemoryAcpStreamPair();
  addTearDown(pair.close);
  return AcpEventMapper(
    sessionId: 'sess_mapper_test',
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    namespace: const VfsNamespace.empty(),
    jjContext: JjTxContext(),
    extraSyscallDescriptors: extraSyscallDescriptors,
  );
}

void main() {
  group('WP-4 ACP Renewal RPCs & EventMapper [D-1403][D-1404][D-1411]..[D-1415]',
      () {
    test('AcpEventMapper maps new board & shared board syscalls ([D-1403], [D-1404])',
        () {
      // Kanban board syscalls are no longer in the core catalog ([D-2010]):
      // they resolve only via the mounted Kanban service descriptors.
      final kanbanMapper = _buildTestMapper(
        extraSyscallDescriptors: _kanbanExtraSyscallDescriptors(),
      );
      // Shared-board syscalls remain core descriptors: no extra needed.
      final coreMapper = _buildTestMapper();

      expect(kanbanMapper.mapToolKind('sys_board_list'), equals('read'));
      expect(coreMapper.mapToolKind('sys_shared_board_list'), equals('read'));
      expect(coreMapper.mapToolKind('sys_shared_board_read'), equals('read'));
      expect(kanbanMapper.mapToolKind('sys_board_update'), equals('edit'));
      expect(kanbanMapper.mapToolKind('sys_board_reorder'), equals('edit'));
      expect(coreMapper.mapToolKind('sys_shared_board_write'), equals('edit'));
      // Remaining Kanban six kinds, via the same mounted descriptors.
      expect(kanbanMapper.mapToolKind('sys_dispatch_card'), equals('edit'));
      expect(kanbanMapper.mapToolKind('sys_board_transition'), equals('edit'));
      expect(kanbanMapper.mapToolKind('sys_task_stack'), equals('edit'));

      expect(
        kanbanMapper.formatToolTitle('sys_board_list', const <String, dynamic>{}),
        equals('List board cards'),
      );
      expect(
        kanbanMapper.formatToolTitle(
          'sys_board_update',
          const <String, dynamic>{'cardId': 'card_01'},
        ),
        equals('Update card card_01'),
      );
      expect(
        kanbanMapper.formatToolTitle('sys_board_reorder', const <String, dynamic>{}),
        equals('Reorder board cards'),
      );
      expect(
        kanbanMapper.formatToolTitle(
          'sys_dispatch_card',
          const <String, dynamic>{'title': 'Hello'},
        ),
        equals('Dispatch card: Hello'),
      );
      expect(
        kanbanMapper.formatToolTitle(
          'sys_board_transition',
          const <String, dynamic>{'cardId': 'card_01', 'toState': 'ready'},
        ),
        equals('Board card_01 -> ready'),
      );
      expect(
        kanbanMapper.formatToolTitle(
          'sys_task_stack',
          const <String, dynamic>{'action': 'list', 'taskId': 'task_01'},
        ),
        equals('Task stack list task_01'),
      );
      expect(
        coreMapper.formatToolTitle(
          'sys_shared_board_list',
          const <String, dynamic>{},
        ),
        equals('List shared boards'),
      );
      expect(
        coreMapper.formatToolTitle(
          'sys_shared_board_read',
          const <String, dynamic>{'boardId': 'notes_1'},
        ),
        equals('Read shared board notes_1'),
      );
      expect(
        coreMapper.formatToolTitle(
          'sys_shared_board_read',
          const <String, dynamic>{},
        ),
        equals('Read active shared board'),
      );
      expect(
        coreMapper.formatToolTitle(
          'sys_shared_board_write',
          const <String, dynamic>{'mode': 'append', 'boardId': 'notes_1'},
        ),
        equals('Write shared board notes_1 (append)'),
      );
    });

    test(
        '[D-1411] workspace_browse & workspace_switch (Zero-Side-Effect rejection, clean rebind, initJjIfMissing, attach/detach)',
        () async {
      final parentDir = createTempTestDir('fm_wp4_ws_parent_');
      final repoA = initJjRepoAt(
        p.join(parentDir.path, 'repo_a'),
        initialFiles: const <String, String>{'marker.txt': 'FROM_REPO_A\n'},
        initialCommit: true,
      );
      final repoB = initJjRepoAt(
        p.join(parentDir.path, 'repo_b'),
        initialFiles: const <String, String>{'marker.txt': 'FROM_REPO_B\n'},
        initialCommit: true,
      );
      final nonJjDir = Directory(p.join(parentDir.path, 'plain_dir'))
        ..createSync(recursive: true);
      final plainFile = File(p.join(parentDir.path, 'readme.txt'))
        ..writeAsStringSync('hello\n');
      final botHome = _initBotHome('fm_wp4_ws_home_');

      final fakeLlm = ScriptedFakeLlmDriver(
        onChat: (req, _) {
          final msgs = req.prompt.messages;
          final lastUser = msgs.lastWhere((m) => m.role == ProjectedRole.user);
          final text = lastUser.content;
          if (text.contains('read marker') &&
              !msgs.any((m) => m.role == ProjectedRole.tool)) {
            return <LlmStreamEvent>[
              LlmToolCallEvent(
                LlmToolCallSpec(
                  id: 'tc_read_marker',
                  name: 'sys_read_lines',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/marker.txt',
                  },
                ),
              ),
              makeLlmDoneEvent(
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'tc_read_marker',
                    name: 'sys_read_lines',
                    arguments: const <String, dynamic>{
                      'path': '/workspace/marker.txt',
                    },
                  ),
                ],
              ),
            ];
          }
          final toolMsg =
              msgs.where((m) => m.role == ProjectedRole.tool).toList();
          final reply = toolMsg.isNotEmpty
              ? 'Read result: ${toolMsg.last.content}'
              : 'Ack.';
          return <LlmStreamEvent>[
            LlmTextDelta(reply),
            makeLlmDoneEvent(content: reply),
          ];
        },
      );

      final pair = InMemoryAcpStreamPair();
      final serverPeer = JsonRpcPeer(input: pair.serverIn, output: pair.serverOut);
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          startupModel: 'local-ollama/gemma4:12b',
          modelPolicy: _testAllowLocalPolicy(),
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: fakeLlm,
              },
              contextWindowSource: const FixedContextWindowSource(),
            ),
          ),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final workspaceEvents = <Map<String, dynamic>>[];
      final sessionUpdates = <Map<String, dynamic>>[];
      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == '_fm_agent_os/workspace_event') {
            workspaceEvents.add(Map<String, dynamic>.from(params));
          } else if (method == 'session/update') {
            sessionUpdates.add(Map<String, dynamic>.from(params['update'] as Map));
          }
        },
      );

      await clientPeer.sendRequest('initialize', const <String, dynamic>{
        'protocolVersion': 1,
      });

      // 1. workspace_browse lists children and marks .jj repos; rejects missing/file paths.
      final browseRes = await clientPeer.sendRequest(
        '_fm_agent_os/workspace_browse',
        <String, dynamic>{'path': parentDir.path},
      ) as Map<String, dynamic>;
      expect(browseRes['isJjRepo'], isFalse);
      final entries = (browseRes['entries'] as List).cast<Map<String, dynamic>>();
      final byName = <String, Map<String, dynamic>>{
        for (final e in entries) e['name'] as String: e,
      };
      expect(byName['repo_a']?['isJjRepo'], isTrue);
      expect(byName['repo_b']?['isJjRepo'], isTrue);
      expect(byName['plain_dir']?['isJjRepo'], isFalse);

      await expectLater(
        clientPeer.sendRequest(
          '_fm_agent_os/workspace_browse',
          <String, dynamic>{'path': p.join(parentDir.path, 'does_not_exist')},
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map?)?['reason'],
                'reason',
                'DIRECTORY_NOT_FOUND',
              ),
        ),
      );
      await expectLater(
        clientPeer.sendRequest(
          '_fm_agent_os/workspace_browse',
          <String, dynamic>{'path': plainFile.path},
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map?)?['reason'],
                'reason',
                'NOT_A_DIRECTORY',
              ),
        ),
      );

      // 2. Open Mode A session on repoA.
      final newRes = await clientPeer.sendRequest('session/new', <String, dynamic>{
        'cwd': repoA.path,
      }) as Map<String, dynamic>;
      final sessionId = newRes['sessionId'] as String;
      expect(server.activeWorkspaceCwd, equals(p.normalize(repoA.path)));
      expect(server.activeAgentHomeDir, isNull);

      // 3. Switching to a non-.jj dir fails with NOT_A_JJ_REPO & zero side effects.
      await expectLater(
        clientPeer.sendRequest(
          '_fm_agent_os/workspace_switch',
          <String, dynamic>{'cwd': nonJjDir.path},
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map?)?['reason'],
                'reason',
                'NOT_A_JJ_REPO',
              ),
        ),
      );
      expect(server.activeWorkspaceCwd, equals(p.normalize(repoA.path)));
      expect(workspaceEvents, isEmpty);

      // 4. Switch to repoB + dynamically attach botHome (Mode A -> Mode C).
      final switchRes = await clientPeer.sendRequest(
        '_fm_agent_os/workspace_switch',
        <String, dynamic>{
          'cwd': repoB.path,
          'agentHomeDir': botHome.path,
        },
      ) as Map<String, dynamic>;
      expect(switchRes['ok'], isTrue);
      expect(switchRes['botMode'], isTrue);
      expect(switchRes['mode'], equals('mode_c'));
      expect(switchRes['needsBootstrap'], isFalse);
      expect(switchRes['jjChangeId'], isNotEmpty);
      expect(switchRes['reboundChatSessionCount'], equals(1));
      expect(workspaceEvents, hasLength(1));
      expect(workspaceEvents.single['mode'], equals('mode_c'));

      // Rebound session reads marker.txt from repoB and emits each message chunk once
      // (confirming stale AcpSessionEntry.eventSubscription was cancelled).
      sessionUpdates.clear();
      final promptRes = await clientPeer.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': sessionId,
        'prompt': const <Map<String, dynamic>>[
          <String, dynamic>{'type': 'text', 'text': 'Please read marker now'},
        ],
      }) as Map<String, dynamic>;
      expect(promptRes['stopReason'], equals('end_turn'));
      final msgChunks = sessionUpdates
          .where((u) => u['sessionUpdate'] == 'agent_message_chunk')
          .map((u) => (u['content'] as Map)['text'] as String)
          .toList();
      expect(msgChunks, hasLength(1));
      expect(msgChunks.single, contains('FROM_REPO_B'));

      // 5. Switch with initJjIfMissing: true initializes plain_dir and detaches Bot Home -> Mode A.
      final detachRes = await clientPeer.sendRequest(
        '_fm_agent_os/workspace_switch',
        <String, dynamic>{
          'cwd': nonJjDir.path,
          'detachBotHome': true,
          'initJjIfMissing': true,
        },
      ) as Map<String, dynamic>;
      expect(detachRes['ok'], isTrue);
      expect(detachRes['botMode'], isFalse);
      expect(detachRes['mode'], equals('mode_a'));
      expect(Directory(p.join(nonJjDir.path, '.jj')).existsSync(), isTrue);
      expect(server.activeAgentHomeDir, isNull);
    });

    test(
        '[D-1412] board_update, board_reorder, board_decompose_preview, board_batch_create, and task_notification chat_event',
        () async {
      final repoDir = initTempJjRepo(
        prefix: 'fm_wp4_board_repo_',
        initialFiles: const <String, String>{'lib/app.dart': 'void main() {}\n'},
        initialCommit: true,
      );
      final botHome = _initBotHome('fm_wp4_board_home_');

      final fakeLlm = ScriptedFakeLlmDriver(
        onChat: (req, _) {
          const jsonReply = '''
```json
{
  "analysisSummary": "Split work into schema and handler tasks.",
  "subtasks": [
    {
      "tempId": "sub_1",
      "title": "Define schema",
      "description": "Add data types",
      "acceptanceCriteria": "Types compile",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "reviewer",
      "stackOnTempId": null
    },
    {
      "tempId": "sub_2",
      "title": "Wire handler",
      "description": "Connect RPC",
      "acceptanceCriteria": "Tests pass",
      "assigneePersonaId": "implementer",
      "reviewerPersonaId": "reviewer",
      "stackOnTempId": "sub_1"
    }
  ]
}
```''';
          return <LlmStreamEvent>[
            makeLlmDoneEvent(content: jsonReply),
          ];
        },
      );

      final pair = InMemoryAcpStreamPair();
      final serverPeer = JsonRpcPeer(input: pair.serverIn, output: pair.serverOut);
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
          modelPolicy: _testAllowLocalPolicy(),
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: fakeLlm,
              },
              contextWindowSource: const FixedContextWindowSource(),
            ),
          ),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final chatEvents = <Map<String, dynamic>>[];
      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == '_fm_agent_os/chat_event') {
            chatEvents.add(Map<String, dynamic>.from(params));
          }
        },
      );

      await clientPeer.sendRequest('initialize', const <String, dynamic>{
        'protocolVersion': 1,
      });

      // 1. board_decompose_preview creates 0 cards.
      final previewRes = await clientPeer.sendRequest(
        '_fm_agent_os/board_decompose_preview',
        <String, dynamic>{
          'cwd': repoDir.path,
          'requirementText': 'Implement schema and handler.',
          'analyzerPersonaId': 'architect',
          'originChatContextId': 'chat:direct:architect',
        },
      ) as Map<String, dynamic>;
      final preview = previewRes['preview'] as Map<String, dynamic>;
      expect(preview['previewId'], startsWith('dec_'));
      expect((preview['subtasks'] as List), hasLength(2));

      final listBefore = await clientPeer.sendRequest(
        '_fm_agent_os/board_list',
        <String, dynamic>{'cwd': repoDir.path},
      ) as Map<String, dynamic>;
      expect((listBefore['cards'] as List), isEmpty);

      // 2. board_batch_create rejects empty items with EMPTY_DECOMPOSITION_COMMIT.
      await expectLater(
        clientPeer.sendRequest(
          '_fm_agent_os/board_batch_create',
          <String, dynamic>{'cwd': repoDir.path, 'items': const <Object>[]},
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map?)?['reason'],
                'reason',
                'EMPTY_DECOMPOSITION_COMMIT',
              ),
        ),
      );

      // 3. Commit batch create from preview items.
      final batchRes = await clientPeer.sendRequest(
        '_fm_agent_os/board_batch_create',
        <String, dynamic>{
          'cwd': repoDir.path,
          'originChatContextId': 'chat:direct:architect',
          'originPersonaId': 'architect',
          'items': preview['subtasks'],
        },
      ) as Map<String, dynamic>;
      final createdCards =
          (batchRes['cards'] as List).cast<Map<String, dynamic>>();
      expect(createdCards, hasLength(2));
      final card1Id = createdCards[0]['cardId'] as String;
      final card2Id = createdCards[1]['cardId'] as String;
      expect(createdCards[1]['parentTaskId'], equals(card1Id));

      // 4. board_update modifies metadata & guards implementedByPersonaIds / SoD.
      final updatedRes = await clientPeer.sendRequest(
        '_fm_agent_os/board_update',
        <String, dynamic>{
          'cwd': repoDir.path,
          'cardId': card1Id,
          'title': 'Define schema (revised)',
          'budget': const <String, dynamic>{'maxTotalTokens': 50000},
        },
      ) as Map<String, dynamic>;
      expect(
        (updatedRes['card'] as Map)['title'],
        equals('Define schema (revised)'),
      );

      await expectLater(
        clientPeer.sendRequest(
          '_fm_agent_os/board_update',
          <String, dynamic>{
            'cwd': repoDir.path,
            'cardId': card1Id,
            'implementedByPersonaIds': const <String>['spoofed'],
          },
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map?)?['reason'],
            'reason',
            'IMMUTABLE_GOVERNANCE_FIELD',
          ),
        ),
      );

      await expectLater(
        clientPeer.sendRequest(
          '_fm_agent_os/board_update',
          <String, dynamic>{
            'cwd': repoDir.path,
            'cardId': card1Id,
            'assigneePersonaId': 'implementer',
            'reviewerPersonaId': 'implementer',
          },
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map?)?['reason'],
            'reason',
            'REVIEWER_SAME_AS_ASSIGNEE',
          ),
        ),
      );

      // 5. board_reorder moves card2 ahead of card1.
      final reorderRes = await clientPeer.sendRequest(
        '_fm_agent_os/board_reorder',
        <String, dynamic>{
          'cwd': repoDir.path,
          'orderedCardIds': <String>[card2Id, card1Id],
        },
      ) as Map<String, dynamic>;
      final reordered =
          (reorderRes['cards'] as List).cast<Map<String, dynamic>>();
      expect(reordered.first['cardId'], equals(card2Id));

      // 6. Transition card1 to blocked triggers task_notification chat_event to originChatContextId.
      await clientPeer.sendRequest(
        '_fm_agent_os/board_transition',
        <String, dynamic>{
          'cwd': repoDir.path,
          'cardId': card1Id,
          'toState': 'blocked',
          'comment': 'Waiting for API spec',
        },
      );
      final coord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
        agentHomeDir: botHome.path,
        targetWorkspaceDir: repoDir.path,
      )!;
      await coord.chatNotificationBridge.waitForIdle();
      await Future<void>.delayed(const Duration(milliseconds: 30));

      final taskNotifs = chatEvents
          .where((e) => e['eventKind'] == 'task_notification')
          .toList();
      expect(taskNotifs, isNotEmpty);
      expect(taskNotifs.last['streamContextId'], equals('chat:direct:architect'));
    });

    test(
        '[D-1413] shared_board_list/get/save/set_active/delete & shared_board_event + Mode A / traversal guards',
        () async {
      final botHome = _initBotHome('fm_wp4_sb_home_');

      // Mode A server rejects shared board RPCs with SHARED_BOARD_REQUIRES_BOT_HOME.
      final pairA = InMemoryAcpStreamPair();
      final serverA = AcpServer(
        peer: JsonRpcPeer(input: pairA.serverIn, output: pairA.serverOut),
      );
      addTearDown(() async {
        await serverA.dispose();
        await pairA.close();
      });
      final clientA = JsonRpcPeer(input: pairA.clientIn, output: pairA.clientOut);
      await expectLater(
        clientA.sendRequest('_fm_agent_os/shared_board_list', const <String, dynamic>{}),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map?)?['reason'],
                'reason',
                'SHARED_BOARD_REQUIRES_BOT_HOME',
              ),
        ),
      );

      // Mode B/C server CRUD & real-time events.
      final pair = InMemoryAcpStreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(defaultAgentHomeDir: botHome.path),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });
      final events = <Map<String, dynamic>>[];
      final client = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == '_fm_agent_os/shared_board_event') {
            events.add(Map<String, dynamic>.from(params));
          }
        },
      );

      // Traversal boardId rejected.
      await expectLater(
        client.sendRequest('_fm_agent_os/shared_board_save', const <String, dynamic>{
          'boardId': '../SOUL',
          'contentMarkdown': 'evil',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map?)?['reason'],
            'reason',
            'INVALID_SHARED_BOARD_ID',
          ),
        ),
      );

      final saved1 = await client.sendRequest(
        '_fm_agent_os/shared_board_save',
        const <String, dynamic>{
          'boardId': 'design_notes',
          'title': 'Design Notes',
          'contentMarkdown': '# Overview\nInitial body',
        },
      ) as Map<String, dynamic>;
      expect(saved1['activeBoardId'], equals('design_notes'));
      expect((saved1['board'] as Map)['title'], equals('Design Notes'));

      await client.sendRequest(
        '_fm_agent_os/shared_board_save',
        const <String, dynamic>{
          'boardId': 'design_notes',
          'mode': 'append',
          'contentMarkdown': '- Point 2',
        },
      );

      final got = await client.sendRequest(
        '_fm_agent_os/shared_board_get',
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect((got['board'] as Map)['contentMarkdown'], contains('- Point 2'));

      await client.sendRequest(
        '_fm_agent_os/shared_board_save',
        const <String, dynamic>{
          'boardId': 'meeting_log',
          'title': 'Meeting Log',
          'contentMarkdown': 'Agenda',
        },
      );
      final setAct = await client.sendRequest(
        '_fm_agent_os/shared_board_set_active',
        const <String, dynamic>{'boardId': 'design_notes'},
      ) as Map<String, dynamic>;
      expect(setAct['activeBoardId'], equals('design_notes'));

      final listed = await client.sendRequest(
        '_fm_agent_os/shared_board_list',
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect((listed['boards'] as List), hasLength(2));

      final deleted = await client.sendRequest(
        '_fm_agent_os/shared_board_delete',
        const <String, dynamic>{'boardId': 'meeting_log'},
      ) as Map<String, dynamic>;
      expect(deleted['deleted'], isTrue);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      final kinds = events.map((e) => e['eventKind']).toList();
      expect(
        kinds,
        containsAll(<String>[
          'board_created',
          'board_updated',
          'board_activated',
          'board_deleted',
        ]),
      );
    });

    test(
        '[D-1414] persona_create, persona_update (partial merge + reload), persona_delete & persona_event',
        () async {
      final botHome = _initBotHome('fm_wp4_persona_home_', subPersonas: const []);

      final pair = InMemoryAcpStreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
          modelPolicy: _testAllowLocalPolicy(),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final personaEvents = <Map<String, dynamic>>[];
      final client = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == '_fm_agent_os/persona_event') {
            personaEvents.add(Map<String, dynamic>.from(params));
          }
        },
      );

      // Reject SVG Data URI icon.
      await expectLater(
        client.sendRequest('_fm_agent_os/persona_create', const <String, dynamic>{
          'personaId': 'auditor',
          'icon': 'data:image/svg+xml;base64,PHN2Zz48L3N2Zz4=',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map?)?['reason'],
            'reason',
            'INVALID_PERSONA_ICON',
          ),
        ),
      );

      final created = await client.sendRequest(
        '_fm_agent_os/persona_create',
        const <String, dynamic>{
          'personaId': 'security_auditor',
          'displayName': 'Security Auditor',
          'icon': 'preset:security',
          'temperature': 0.2,
          'soulMd': '# Security Auditor\nAudit security boundaries.\n',
        },
      ) as Map<String, dynamic>;
      expect(created['created'], isTrue);
      expect((created['persona'] as Map)['icon'], equals('preset:security'));

      // Partial update changes only icon while preserving displayName.
      final updated = await client.sendRequest(
        '_fm_agent_os/persona_update',
        const <String, dynamic>{
          'personaId': 'security_auditor',
          'icon': 'preset:spark',
        },
      ) as Map<String, dynamic>;
      expect(updated['updated'], isTrue);
      final updatedPersona = updated['persona'] as Map<String, dynamic>;
      expect(updatedPersona['icon'], equals('preset:spark'));
      expect(
        (updatedPersona['manifest'] as Map<String, dynamic>)['displayName'],
        equals('Security Auditor'),
      );

      // Cannot delete default persona.
      await expectLater(
        client.sendRequest('_fm_agent_os/persona_delete', const <String, dynamic>{
          'personaId': 'default',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map?)?['reason'],
            'reason',
            'CANNOT_DELETE_DEFAULT_PERSONA',
          ),
        ),
      );

      final deleted = await client.sendRequest(
        '_fm_agent_os/persona_delete',
        const <String, dynamic>{'personaId': 'security_auditor'},
      ) as Map<String, dynamic>;
      expect(deleted['deleted'], isTrue);
      expect(deleted['archivedPath'], isNotEmpty);

      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(
        personaEvents.map((e) => e['eventKind']).toList(),
        equals(<String>['persona_created', 'persona_updated', 'persona_deleted']),
      );
    });

    test(
        '[D-1415] Mode A auto chat_history, direct chat non-hijack, group_chat_send/cancel, growth_status, offline reflect & ACP update purity',
        () async {
      final repoDir = initTempJjRepo(
        prefix: 'fm_wp4_chat_repo_',
        initialFiles: const <String, String>{'README.md': 'hello\n'},
        initialCommit: true,
      );
      final botHome = _initBotHome(
        'fm_wp4_chat_home_',
        subPersonas: const <String>['architect', 'implementer'],
      );

      // 1. Mode A auto chat timeline recording & retrieval (`chat:direct:mode_a`).
      final modeAPair = InMemoryAcpStreamPair();
      final modeALlm = ScriptedFakeLlmDriver(
        defaultResponseContent: 'Mode A reply.',
        emitTextDelta: true,
      );
      final modeAServer = AcpServer(
        peer: JsonRpcPeer(input: modeAPair.serverIn, output: modeAPair.serverOut),
        config: AcpServerConfig(
          startupModel: 'local-ollama/gemma4:12b',
          modelPolicy: _testAllowLocalPolicy(),
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: modeALlm,
              },
              contextWindowSource: const FixedContextWindowSource(),
            ),
          ),
        ),
      );
      addTearDown(() async {
        await modeAServer.dispose();
        await modeAPair.close();
      });
      final modeAClient =
          JsonRpcPeer(input: modeAPair.clientIn, output: modeAPair.clientOut);
      final modeANew = await modeAClient.sendRequest('session/new', <String, dynamic>{
        'cwd': repoDir.path,
      }) as Map<String, dynamic>;
      await modeAClient.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': modeANew['sessionId'],
        'prompt': const <Map<String, dynamic>>[
          <String, dynamic>{'type': 'text', 'text': 'Hello Mode A'},
        ],
      });
      final modeAHistory = await modeAClient.sendRequest(
        '_fm_agent_os/chat_history',
        const <String, dynamic>{'mode': 'single'},
      ) as Map<String, dynamic>;
      expect(modeAHistory['streamContextId'], equals('chat:direct:mode_a'));
      expect(modeAHistory['personaId'], equals('mode_a'));
      final modeAEntries =
          (modeAHistory['entries'] as List).cast<Map<String, dynamic>>();
      expect(modeAEntries, hasLength(2));
      expect(modeAEntries[0]['text'], equals('Hello Mode A'));
      expect(modeAEntries[1]['text'], equals('Mode A reply.'));

      // 2. Mode C server: direct chat non-hijack, group chat U-01, growth_status, offline reflect.
      final llmCallsByPersona = <String>[];
      final fakeBotLlm = ScriptedFakeLlmDriver(
        onChat: (req, _) {
          final msgs = req.prompt.messages;
          final sys = msgs.first.content;
          final lastUser =
              msgs.lastWhere((m) => m.role == ProjectedRole.user).content;
          String speaker = 'default';
          if (sys.contains('# architect')) {
            speaker = 'architect';
          } else if (sys.contains('# implementer')) {
            speaker = 'implementer';
          }
          llmCallsByPersona.add(speaker);

          // Round-robin intent check returns [PASS] so group converges cleanly.
          if (lastUser.contains('[PASS]')) {
            return <LlmStreamEvent>[
              const LlmTextDelta('[PASS]'),
              makeLlmDoneEvent(content: '[PASS]'),
            ];
          }
          final reply = 'Reply from $speaker';
          return <LlmStreamEvent>[
            LlmTextDelta(reply),
            makeLlmDoneEvent(content: reply),
          ];
        },
      );

      final fakeRetro = _FakeNoopRetroExecutor();
      final pair = InMemoryAcpStreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
          modelPolicy: _testAllowLocalPolicy(),
          retrospectiveExecutor: fakeRetro,
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: fakeBotLlm,
              },
              contextWindowSource: const FixedContextWindowSource(),
            ),
          ),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final allUpdates = <Map<String, dynamic>>[];
      final chatEvents = <Map<String, dynamic>>[];
      final client = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == 'session/update') {
            allUpdates.add(Map<String, dynamic>.from(params['update'] as Map));
          } else if (method == '_fm_agent_os/chat_event') {
            chatEvents.add(Map<String, dynamic>.from(params));
          }
        },
      );

      // Direct fixed-profile chat (`chat:direct:architect`) MUST NOT be hijacked by `@implementer`.
      final archSession = await client.sendRequest('session/new', <String, dynamic>{
        'cwd': repoDir.path,
        '_meta': const <String, dynamic>{
          'fm_agent_os/personaId': 'architect',
          'fm_agent_os/contextId': 'chat:direct:architect',
        },
      }) as Map<String, dynamic>;

      llmCallsByPersona.clear();
      await client.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': archSession['sessionId'],
        'prompt': const <Map<String, dynamic>>[
          <String, dynamic>{
            'type': 'text',
            'text': '@implementer please verify this with architect',
          },
        ],
        '_meta': const <String, dynamic>{
          'fm_agent_os/targetPersonaId': 'architect',
          'fm_agent_os/contextId': 'chat:direct:architect',
        },
      });
      expect(llmCallsByPersona, equals(<String>['architect']));

      final archHistory = await client.sendRequest(
        '_fm_agent_os/chat_history',
        const <String, dynamic>{'mode': 'single', 'personaId': 'architect'},
      ) as Map<String, dynamic>;
      expect(archHistory['streamContextId'], equals('chat:direct:architect'));
      expect((archHistory['entries'] as List), hasLength(2));

      // Group chat U-01: @architect speaks, others [PASS] (0 chunks emitted for [PASS]), converges.
      allUpdates.clear();
      chatEvents.clear();
      final groupRes = await client.sendRequest(
        '_fm_agent_os/group_chat_send',
        <String, dynamic>{
          'cwd': repoDir.path,
          'message': '@architect outline the plan',
          'maxBotTurns': 5,
        },
      ) as Map<String, dynamic>;
      expect(groupRes['ok'], isTrue);
      expect(groupRes['botTurnsExecuted'], equals(1));
      expect(groupRes['stopReason'], equals('converged_all_pass'));
      expect(groupRes['speakers'], equals(<String>['architect']));
      expect(
        chatEvents.map((e) => e['eventKind']).toSet(),
        containsAll(<String>[
          'message_appended',
          'speaking_state',
          'group_round_finished',
        ]),
      );

      // Verify zero [PASS] chunks leaked and strict ACP v1 update root key purity.
      for (final u in allUpdates) {
        for (final key in u.keys) {
          expect(
            _allowedUpdateKeys.contains(key),
            isTrue,
            reason: 'Non-standard root key "$key" in update: $u',
          );
        }
        if (u['sessionUpdate'] == 'agent_message_chunk') {
          expect((u['content'] as Map)['text'], isNot(contains('[PASS]')));
        }
      }

      // Group chat validation error & cancel RPC.
      await expectLater(
        client.sendRequest('_fm_agent_os/group_chat_send', <String, dynamic>{
          'cwd': repoDir.path,
          'message': 'invalid',
          'maxBotTurns': 99,
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map?)?['reason'],
            'reason',
            'INVALID_MAX_BOT_TURNS',
          ),
        ),
      );
      final cancelRes = await client.sendRequest(
        '_fm_agent_os/group_chat_cancel',
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect(cancelRes['ok'], isTrue);
      expect(cancelRes['cancelled'], isFalse);

      // growth_status & offline personaId reflect.
      final growthStatus = await client.sendRequest(
        '_fm_agent_os/growth_status',
        const <String, dynamic>{'recentJobLimit': 10},
      ) as Map<String, dynamic>;
      expect(growthStatus['agentHomeDir'], equals(p.normalize(botHome.path)));
      expect(growthStatus['personas'], isA<List<dynamic>>());

      final reflectRes = await client.sendRequest(
        '_fm_agent_os/reflect',
        const <String, dynamic>{
          'personaId': 'implementer',
          'wait': true,
        },
      ) as Map<String, dynamic>;
      expect(reflectRes['personaId'], equals('implementer'));
      expect(reflectRes['status'], equals('noop'));
      expect(reflectRes['noopReason'], equals('No friction detected.'));
    });

    test(
        'Mode A startup on botHome followed by workspace_switch to Bot Mode creates a Bot Mode BoardCoordinator without scopeKey collision',
        () async {
      final botHome = _initBotHome('fm_patch_scopekey_home_');
      final repoDir = initTempJjRepo(
        prefix: 'fm_patch_scopekey_repo_',
        initialFiles: const <String, String>{'README.md': '# Repo\n'},
        initialCommit: true,
      );

      final pair = InMemoryAcpStreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(
          startupModel: 'local-ollama/gemma4:12b',
          modelPolicy: _testAllowLocalPolicy(),
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: ScriptedFakeLlmDriver(
                  onChat: (_, _) => <LlmStreamEvent>[
                    const LlmTextDelta('ok'),
                    makeLlmDoneEvent(content: 'ok'),
                  ],
                ),
              },
              contextWindowSource: const FixedContextWindowSource(),
            ),
          ),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final client = JsonRpcPeer(input: pair.clientIn, output: pair.clientOut);

      // 1. Start in Mode A with cwd == botHome (registers Mode A BoardCoordinator for botHome).
      final modeANew = await client.sendRequest('session/new', <String, dynamic>{
        'cwd': botHome.path,
      }) as Map<String, dynamic>;
      final sid = modeANew['sessionId'] as String;
      final modeACoord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
        agentHomeDir: null,
        targetWorkspaceDir: botHome.path,
      );
      expect(modeACoord, isNotNull);
      expect(modeACoord!.isBotMode, isFalse);

      // 2. Dynamically switch to Bot Mode attaching the same botHome directory and external repoDir.
      final switchRes = await client.sendRequest(
        '_fm_agent_os/workspace_switch',
        <String, dynamic>{
          'sessionId': sid,
          'agentHomeDir': botHome.path,
          'cwd': repoDir.path,
        },
      ) as Map<String, dynamic>;
      expect(switchRes['agentHomeDir'], equals(p.normalize(botHome.path)));
      expect(switchRes['cwd'], equals(p.normalize(repoDir.path)));

      // 3. Board RPCs must use a distinct Bot Mode coordinator persisting under <botHome>/board/cards/.
      final listRes = await client.sendRequest(
        '_fm_agent_os/board_list',
        <String, dynamic>{
          'sessionId': sid,
          'agentHomeDir': botHome.path,
          'cwd': repoDir.path,
        },
      ) as Map<String, dynamic>;
      expect(listRes['mode'], equals('mode_c'));

      final createRes = await client.sendRequest(
        '_fm_agent_os/board_create',
        <String, dynamic>{
          'sessionId': sid,
          'agentHomeDir': botHome.path,
          'cwd': repoDir.path,
          'cardId': 'card_bot_mode',
          'title': 'Bot Mode card after workspace_switch',
          'assigneePersonaId': 'implementer',
          'reviewerPersonaId': 'architect',
        },
      ) as Map<String, dynamic>;
      final createdCard = Map<String, dynamic>.from(createRes['card'] as Map);
      expect(createdCard['cardId'], equals('card_bot_mode'));

      final botCoord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
        agentHomeDir: botHome.path,
        targetWorkspaceDir: repoDir.path,
      );
      expect(botCoord, isNotNull);
      expect(identical(botCoord, modeACoord), isFalse);
      expect(botCoord!.isBotMode, isTrue);
      expect(botCoord.agentHomeDir, equals(p.normalize(botHome.path)));

      expect(
        File(p.join(botHome.path, 'board', 'cards', 'card_bot_mode', 'card.md'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(
          p.join(
            botHome.path,
            '.agent_os',
            'kanban',
            'cards',
            'card_bot_mode.json',
          ),
        ).existsSync(),
        isFalse,
      );
    });
  });
}

class _FakeNoopRetroExecutor implements RetrospectiveJobExecutor {
  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.noop,
      action: 'noop',
      noopReason: 'No friction detected.',
    );
  }
}
