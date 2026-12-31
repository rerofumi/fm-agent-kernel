import 'dart:async';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_observer/agent_observer.dart' as observer;
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_shared_board/agent_shared_board.dart' as shared_board;
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

/// Builds a [ToolCallNormalizer] backed by a [ServiceRegistry] containing the
/// mounted Kanban and SharedBoard services ([D-2215], [D-2302]).
ToolCallNormalizer _builtinToolCallNormalizer() {
  final registry = ServiceRegistry(<SystemService>[
    kanban.KanbanSystemService(),
    shared_board.SharedBoardSystemService(),
  ]);
  return ToolCallNormalizer.fromRegistry(registry);
}

/// Builds a display-only [AcpEventMapper] (`mapToolKind`/`formatToolTitle`
/// never emit), reusing the broadcast-controller peer pattern used above.
AcpEventMapper _buildTestMapper({
  ToolCallNormalizer? toolCallNormalizer,
}) {
  final inbound = StreamController<List<int>>.broadcast();
  final outbound = StreamController<List<int>>.broadcast();
  final peer = JsonRpcPeer(input: inbound.stream, output: outbound.sink);
  addTearDown(() async {
    await peer.close(closeOutput: false);
    await inbound.close();
    await outbound.close();
  });
  return AcpEventMapper(
    sessionId: 'sess_catalog_test',
    peer: peer,
    namespace: const VfsNamespace.empty(),
    jjContext: JjTxContext(),
    toolCallNormalizer: toolCallNormalizer,
  );
}

void main() {
  group('AcpRpcRouter & AcpServer self-registration [D-1920]', () {
    const expectedRequestMethods = <String>{
      // Session (11)
      AcpMethods.initialize,
      AcpMethods.sessionNew,
      AcpMethods.sessionSetConfigOption,
      AcpMethods.sessionSetMode,
      AcpMethods.sessionPrompt,
      AcpMethods.sessionResume,
      AcpMethods.status,
      AcpMethods.runtimeSettingsGet,
      AcpMethods.runtimeSettingsSet,
      AcpMethods.signal,
      AcpMethods.processes,
      // VCS / Stack (8)
      AcpMethods.txRollback,
      AcpMethods.txSquash,
      AcpMethods.jjDiff,
      kanban.KanbanRpcMethods.stackList,
      kanban.KanbanRpcMethods.stackCreate,
      kanban.KanbanRpcMethods.stackUpdate,
      kanban.KanbanRpcMethods.stackEdit,
      kanban.KanbanRpcMethods.stackSync,
      // Context / Growth / Persona (13)
      AcpMethods.contextInspect,
      AcpMethods.contextReload,
      AcpMethods.reflect,
      AcpMethods.growthStatus,
      AcpMethods.skillsList,
      AcpMethods.growthTimeline,
      AcpMethods.growthRevert,
      AcpMethods.skillPromoteShared,
      AcpMethods.personaList,
      AcpMethods.personaInspect,
      AcpMethods.personaCreate,
      AcpMethods.personaUpdate,
      AcpMethods.personaDelete,
      // Board (15)
      kanban.KanbanRpcMethods.boardList,
      kanban.KanbanRpcMethods.boardCreate,
      kanban.KanbanRpcMethods.boardUpdate,
      kanban.KanbanRpcMethods.boardReorder,
      kanban.KanbanRpcMethods.boardDecomposePreview,
      kanban.KanbanRpcMethods.boardBatchCreate,
      kanban.KanbanRpcMethods.boardTransition,
      kanban.KanbanRpcMethods.boardDispatch,
      kanban.KanbanRpcMethods.boardAnswerInput,
      kanban.KanbanRpcMethods.boardRunReview,
      kanban.KanbanRpcMethods.boardRetryIntegrate,
      kanban.KanbanRpcMethods.boardArchive,
      kanban.KanbanRpcMethods.boardDelete,
      kanban.KanbanRpcMethods.boardBatchDelete,
      kanban.KanbanRpcMethods.boardPlanSquash,
      // Workspace (2)
      AcpMethods.workspaceBrowse,
      AcpMethods.workspaceSwitch,
      // Shared Board (5)
      AcpMethods.sharedBoardList,
      AcpMethods.sharedBoardGet,
      AcpMethods.sharedBoardSave,
      AcpMethods.sharedBoardSetActive,
      AcpMethods.sharedBoardDelete,
      // Chat (4)
      AcpMethods.chatHistory,
      AcpMethods.chatNewSession,
      AcpMethods.groupChatSend,
      AcpMethods.groupChatCancel,
      // Observer (2)
      observer.ObserverRpcMethods.summary,
      observer.ObserverRpcMethods.reset,
      // MCP Hub (4)
      AcpMethods.mcpHubStatus,
      AcpMethods.mcpHubServers,
      AcpMethods.mcpHubReload,
      AcpMethods.mcpHubDisconnect,
      // Decision (1)
      AcpMethods.decisionStatus,
      // Auto Approval (2)
      AcpMethods.autoApprovalStatus,
      AcpMethods.autoApprovalSetMode,
      // Verification (1)
      AcpMethods.verificationStatus,
    };

    test('AcpServer registers all 68 client->daemon RPC routes and session/cancel notification',
        () async {
      final inbound = StreamController<List<int>>.broadcast();
      final outbound = StreamController<List<int>>.broadcast();
      final peer = JsonRpcPeer(
        input: inbound.stream,
        output: outbound.sink,
      );
      final server = AcpServer(peer: peer);
      addTearDown(() async {
        await server.dispose();
        await peer.close(closeOutput: false);
        await inbound.close();
        await outbound.close();
      });

      final registered = server.rpcRouter.registeredRequestMethods.toSet();
      expect(registered, equals(expectedRequestMethods));
      expect(
        server.rpcRouter.hasNotificationRoute(AcpNotifications.sessionCancel),
        isTrue,
      );

      // Verify role-segregated host interfaces are all implemented by AcpServer.
      expect(server, isA<AcpServerHost>());
      expect(server, isA<AcpRuntimeServicesHost>());
      expect(server, isA<AcpWorkspaceScopeHost>());
      expect(server, isA<AcpSessionRegistryHost>());
      expect(server, isA<AcpEventNotificationHost>());
    });

    test('returns -32601 for all 5 shared_board RPCs when SharedBoardSystemService is unmounted',
        () async {
      final inbound = StreamController<List<int>>.broadcast();
      final outbound = StreamController<List<int>>.broadcast();
      final peer = JsonRpcPeer(
        input: inbound.stream,
        output: outbound.sink,
      );
      final server = AcpServer(
        peer: peer,
        config: const AcpServerConfig(services: <SystemService>[]),
      );
      addTearDown(() async {
        await server.dispose();
        await peer.close(closeOutput: false);
        await inbound.close();
        await outbound.close();
      });

      for (final method in const <String>[
        AcpMethods.sharedBoardList,
        AcpMethods.sharedBoardGet,
        AcpMethods.sharedBoardSave,
        AcpMethods.sharedBoardSetActive,
        AcpMethods.sharedBoardDelete,
      ]) {
        await expectLater(
          () => server.rpcRouter.dispatchRequest(
            method,
            const <String, dynamic>{},
          ),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.methodNotFound),
          ),
          reason: 'Expected -32601 for unmounted RPC $method',
        );
      }
    });

    test('AcpRpcRouter rejects duplicate route registrations with StateError', () {
      final router = AcpRpcRouter();
      router.registerRequest('test/method', (_) => const <String, dynamic>{});
      expect(
        () => router.registerRequest(
          'test/method',
          (_) => const <String, dynamic>{},
        ),
        throwsStateError,
      );

      router.registerNotification('test/notify', (_) {});
      expect(
        () => router.registerNotification('test/notify', (_) {}),
        throwsStateError,
      );
    });

    test('AcpRpcRouter returns -32601 for unknown requests and ignores unknown notifications',
        () async {
      final router = AcpRpcRouter();

      await expectLater(
        () => router.dispatchRequest('unknown/method', const <String, dynamic>{}),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.methodNotFound)
              .having(
                (e) => e.message,
                'message',
                contains('Method not found: unknown/method'),
              ),
        ),
      );

      await expectLater(
        router.dispatchNotification(
          '_fm_agent_os/unknown_ext_notification',
          const <String, dynamic>{},
        ),
        completes,
      );
    });
  });

  group('kAcpSyscallCatalog & AcpEventMapper catalog coverage [D-1921]', () {
    const validKinds = <String>{
      'read',
      'search',
      'fetch',
      'edit',
      'think',
      'execute',
      'other',
    };

    test('covers SyscallCatalog.coreEntries display descriptors (excluding internal sys_llm_chat) plus mounted Kanban descriptors [D-2010][D-2018]',
        () {
      // Count basis: SyscallCatalog.coreEntries holds 43 entries (after moving
      // Kanban 7, SharedBoard 3, and MCP 2 into Ring 1 SystemServices). kAcpSyscallCatalog
      // holds 42 because the internal sys_llm_chat has no ACP display descriptor.
      const serviceOwnedNames = <String>{
        'sys_dispatch_card',
        'sys_board_list',
        'sys_board_get',
        'sys_board_update',
        'sys_board_reorder',
        'sys_board_transition',
        'sys_task_stack',
        'sys_shared_board_list',
        'sys_shared_board_read',
        'sys_shared_board_write',
        'sys_mcp_list_tools',
        'sys_mcp_call',
      };

      expect(SyscallCatalog.coreEntries, hasLength(43));
      final coreNames =
          SyscallCatalog.coreEntries.map((entry) => entry.name).toSet();
      expect(
        coreNames.intersection(serviceOwnedNames),
        isEmpty,
        reason: 'Ring 1 service syscalls must not be in SyscallCatalog.coreEntries: '
            '${coreNames.intersection(serviceOwnedNames)}',
      );
      expect(kAcpSyscallCatalog, hasLength(42));
      expect(
        kAcpSyscallCatalog.keys.toSet().intersection(serviceOwnedNames),
        isEmpty,
        reason: 'Ring 1 service syscalls must not be in core kAcpSyscallCatalog: '
            '${kAcpSyscallCatalog.keys.toSet().intersection(serviceOwnedNames)}',
      );

      final missing = <String>[];
      for (final entry in SyscallCatalog.coreEntries) {
        if (entry.name == 'sys_llm_chat') {
          continue;
        }
        if (!kAcpSyscallCatalog.containsKey(entry.name)) {
          missing.add(entry.name);
        }
      }
      expect(
        missing,
        isEmpty,
        reason: 'Missing kAcpSyscallCatalog descriptors for: $missing',
      );
      for (final name in kAcpSyscallCatalog.keys) {
        expect(
          coreNames,
          contains(name),
          reason: 'kAcpSyscallCatalog entry not in coreEntries: $name',
        );
      }

      for (final entry in kAcpSyscallCatalog.entries) {
        expect(
          validKinds,
          contains(entry.value.kind),
          reason: 'Invalid ACP tool kind for ${entry.key}: ${entry.value.kind}',
        );
        final expectedSubprocess =
            entry.key == 'sys_spawn' || entry.key == 'sys_wait';
        expect(
          entry.value.isSubprocess,
          equals(expectedSubprocess),
          reason: 'Unexpected isSubprocess flag for ${entry.key}',
        );
      }

      // Mounted-service commands: exactly the Kanban seven in ServiceManifest
      // (6 direct + 1 discoverable + 7 legacyAliases), resolved identically
      // across direct, legacyAlias, and sys_service_call paths ([D-2215]).
      final kanbanManifest = kanban.KanbanSystemService().manifest;
      expect(kanbanManifest.commands, hasLength(7));
      final mountedMapper = _buildTestMapper(
        toolCallNormalizer: _builtinToolCallNormalizer(),
      );
      for (final cmd in kanbanManifest.commands) {
        expect(
          validKinds,
          contains(cmd.displayKind),
          reason: 'Invalid ACP tool kind for ${cmd.name}: ${cmd.displayKind}',
        );
        final envelopeArgs = <String, dynamic>{
          'service': 'kanban',
          'command': cmd.name,
          'args': cmd.example ?? const <String, dynamic>{},
        };
        final expectedTitle = cmd.formatDisplayTitle(
          cmd.example ?? const <String, dynamic>{},
        );
        expect(
          mountedMapper.mapToolKind(kSysServiceCallName, envelopeArgs),
          equals(cmd.displayKind),
          reason: 'Envelope must resolve kind for kanban.${cmd.name}',
        );
        expect(
          mountedMapper.formatToolTitle(kSysServiceCallName, envelopeArgs),
          equals(expectedTitle),
          reason: 'Envelope must resolve title for kanban.${cmd.name}',
        );
        final directName = cmd.directToolNameFor('kanban');
        if (directName != null) {
          expect(
            mountedMapper.mapToolKind(
              directName,
              cmd.example ?? const <String, dynamic>{},
            ),
            equals(cmd.displayKind),
          );
          expect(
            mountedMapper.formatToolTitle(
              directName,
              cmd.example ?? const <String, dynamic>{},
            ),
            equals(expectedTitle),
          );
        }
        for (final alias in cmd.legacyAliases) {
          expect(
            mountedMapper.mapToolKind(
              alias,
              cmd.example ?? const <String, dynamic>{},
            ),
            equals(cmd.displayKind),
          );
          expect(
            mountedMapper.formatToolTitle(
              alias,
              cmd.example ?? const <String, dynamic>{},
            ),
            equals(expectedTitle),
          );
        }
      }
      expect(mountedMapper.mapToolKind('kanban_board_list'), equals('read'));
      expect(
        mountedMapper.formatToolTitle(
          'kanban_board_list',
          const <String, dynamic>{},
        ),
        equals('List board cards'),
      );
      expect(mountedMapper.mapToolKind('sys_board_get'), equals('read'));
      expect(
        mountedMapper.formatToolTitle(
          'sys_board_get',
          const <String, dynamic>{'cardId': 'card_01'},
        ),
        equals('Get board card card_01'),
      );
    });

    test('mapToolKind and formatToolTitle match expected outputs and fallback cleanly',
        () {
      final mapper = _buildTestMapper();
      expect(mapper.mapToolKind('sys_read_lines'), equals('read'));
      expect(mapper.mapToolKind('sys_grep'), equals('search'));
      expect(mapper.mapToolKind('sys_web_fetch'), equals('fetch'));
      expect(mapper.mapToolKind('sys_edit_block'), equals('edit'));
      expect(mapper.mapToolKind('sys_ask_persona'), equals('think'));
      expect(mapper.mapToolKind('sys_exec'), equals('execute'));
      expect(mapper.mapToolKind('sys_spawn'), equals('other'));
      expect(mapper.mapToolKind('custom_unknown_tool'), equals('other'));

      expect(
        mapper.formatToolTitle(
          'sys_read_lines',
          const <String, dynamic>{'path': '/workspace/a.dart', 'startLine': 1, 'endLine': 10},
        ),
        equals('Read /workspace/a.dart (1..10)'),
      );
      expect(
        mapper.formatToolTitle(
          'sys_exec',
          const <String, dynamic>{
            'command': 'dart',
            'args': <String>['test'],
          },
        ),
        equals('Execute: dart test'),
      );
      final serviceMapper = _buildTestMapper(
        toolCallNormalizer: _builtinToolCallNormalizer(),
      );
      expect(
        serviceMapper.formatToolTitle(
          'sys_shared_board_write',
          const <String, dynamic>{'boardId': 'b1', 'mode': 'append'},
        ),
        equals('Update shared board (append): b1'),
      );
      expect(
        mapper.formatToolTitle(
          'custom_unknown_tool',
          const <String, dynamic>{'x': 1},
        ),
        equals('custom_unknown_tool'),
      );
    });

    test('AcpSyscallObserverHook.lazy handles null provider safely and forwards when ready',
        () async {
      final hook = AcpSyscallObserverHook.lazy(() => null);
      expect(hook.name, equals('acp_syscall_observer'));

      final ctx = SyscallHookContext(
        pid: 1,
        sessionId: 'sess-1',
        syscallName: 'sys_read_lines',
        args: const <String, dynamic>{'path': '/workspace/a.dart'},
        ring: ProtectionRing.ring2,
        jjContext: JjTxContext(),
      );
      final before = await hook.beforeSyscall(ctx);
      expect(before, isA<HookAllow>());
      await expectLater(
        hook.afterSyscall(
          ctx,
          const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{}),
        ),
        completes,
      );
    });
  });
}
