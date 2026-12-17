import 'dart:async';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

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
      AcpMethods.stackList,
      AcpMethods.stackCreate,
      AcpMethods.stackUpdate,
      AcpMethods.stackEdit,
      AcpMethods.stackSync,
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
      // Board (14)
      AcpMethods.boardList,
      AcpMethods.boardCreate,
      AcpMethods.boardUpdate,
      AcpMethods.boardReorder,
      AcpMethods.boardDecomposePreview,
      AcpMethods.boardBatchCreate,
      AcpMethods.boardTransition,
      AcpMethods.boardAnswerInput,
      AcpMethods.boardRunReview,
      AcpMethods.boardRetryIntegrate,
      AcpMethods.boardArchive,
      AcpMethods.boardDelete,
      AcpMethods.boardBatchDelete,
      AcpMethods.boardPlanSquash,
      // Workspace (2)
      AcpMethods.workspaceBrowse,
      AcpMethods.workspaceSwitch,
      // Shared Board (5)
      AcpMethods.sharedBoardList,
      AcpMethods.sharedBoardGet,
      AcpMethods.sharedBoardSave,
      AcpMethods.sharedBoardSetActive,
      AcpMethods.sharedBoardDelete,
      // Chat (3)
      AcpMethods.chatHistory,
      AcpMethods.groupChatSend,
      AcpMethods.groupChatCancel,
    };

    test('AcpServer registers all 56 client->daemon RPC routes and session/cancel notification',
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

    test('covers every standard syscall in SyscallCatalog (excluding internal sys_llm_chat)',
        () {
      final missing = <String>[];
      for (final name in SyscallCatalog.entriesByName.keys) {
        if (name == 'sys_llm_chat') {
          continue;
        }
        if (!kAcpSyscallCatalog.containsKey(name)) {
          missing.add(name);
        }
      }
      expect(
        missing,
        isEmpty,
        reason: 'Missing kAcpSyscallCatalog descriptors for: $missing',
      );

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
    });

    test('mapToolKind and formatToolTitle match expected outputs and fallback cleanly',
        () {
      expect(AcpEventMapper.mapToolKind('sys_read_lines'), equals('read'));
      expect(AcpEventMapper.mapToolKind('sys_grep'), equals('search'));
      expect(AcpEventMapper.mapToolKind('sys_web_fetch'), equals('fetch'));
      expect(AcpEventMapper.mapToolKind('sys_edit_block'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_ask_persona'), equals('think'));
      expect(AcpEventMapper.mapToolKind('sys_exec'), equals('execute'));
      expect(AcpEventMapper.mapToolKind('sys_spawn'), equals('other'));
      expect(AcpEventMapper.mapToolKind('custom_unknown_tool'), equals('other'));

      expect(
        AcpEventMapper.formatToolTitle(
          'sys_read_lines',
          const <String, dynamic>{'path': '/workspace/a.dart', 'startLine': 1, 'endLine': 10},
        ),
        equals('Read /workspace/a.dart (1..10)'),
      );
      expect(
        AcpEventMapper.formatToolTitle(
          'sys_exec',
          const <String, dynamic>{
            'command': 'dart',
            'args': <String>['test'],
          },
        ),
        equals('Execute: dart test'),
      );
      expect(
        AcpEventMapper.formatToolTitle(
          'sys_shared_board_write',
          const <String, dynamic>{'boardId': 'b1', 'mode': 'append'},
        ),
        equals('Write shared board b1 (append)'),
      );
      expect(
        AcpEventMapper.formatToolTitle(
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
