import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/context_inspect_formatter.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Test-only second Ring 1 service (`[D-2218]` §5.1 (1)): shares command names
/// `board_get` (`direct` -> `notes_board_get`) and `board_reorder`
/// (`discoverable`, requires approval) with `kanban` to prove zero cross-talk
/// across scopes, approval signatures, ACP display, and audit logs.
class MockNotesService implements SystemService {
  MockNotesService({
    required this.disposeLog,
    this.throwOnDispose = false,
    this.lifecyclePolicy,
  });

  static const String kServiceId = 'notes';
  static const String kScope = 'svc:notes';
  static const String kRpcMethod = '_fm_agent_os/notes_ping';

  final List<String> disposeLog;
  final bool throwOnDispose;
  final SessionLifecyclePolicy? lifecyclePolicy;

  bool mounted = false;
  int boardGetCallCount = 0;
  int boardReorderCallCount = 0;

  @override
  ServiceManifest get manifest => ServiceManifest(
        serviceId: kServiceId,
        version: '1.0.0',
        displayName: 'Mock Notes Service',
        description: 'Lightweight test notes service with overlapping command names.',
        whenToUse: 'Managing test notes in multi-service coexistence tests.',
        rpcMethods: const <String>{kRpcMethod},
        commands: <ServiceCommandSpec>[
          ServiceCommandSpec(
            name: 'board_get',
            description: 'Reads a note by id.',
            inputSchema: const <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'noteId': <String, dynamic>{'type': 'string'},
              },
              'required': <String>['noteId'],
            },
            example: const <String, dynamic>{'noteId': 'n1'},
            effect: ServiceCommandEffect.read,
            requiredRight: CapRight.read,
            exposureTier: ServiceExposureTier.direct,
            exposurePolicy: const SyscallExposurePolicy(),
            legacyAliases: const <String>['sys_notes_board_get'],
            displayKind: 'read',
            formatDisplayTitle: (args) => 'Get note ${args['noteId'] ?? ''}'.trim(),
            buildDisplayResultContent: ({
              required args,
              required resultValue,
              required approvalContent,
              required resolveHostForwardSlash,
              required redactor,
            }) =>
                <Map<String, dynamic>>[
                  acpTextContentBlock('note:${args['noteId'] ?? ''}'),
                ],
            handler: (_, execContext) async {
              boardGetCallCount += 1;
              return SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{
                  'service': kServiceId,
                  'noteId': execContext.args['noteId'] ?? '',
                },
              );
            },
          ),
          ServiceCommandSpec(
            name: 'board_reorder',
            description: 'Reorders notes (requires explicit approval).',
            inputSchema: const <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'noteId': <String, dynamic>{'type': 'string'},
                'position': <String, dynamic>{'type': 'string'},
              },
              'required': <String>['noteId', 'position'],
            },
            example: const <String, dynamic>{
              'noteId': 'n1',
              'position': 'top',
            },
            effect: ServiceCommandEffect.write,
            requiredRight: CapRight.writeCow,
            exposureTier: ServiceExposureTier.discoverable,
            exposurePolicy: const SyscallExposurePolicy(),
            opensPassGateOnMutation: true,
            evaluatePolicy: (_, _, _) async => RingDecision.askUser,
            approvalPreviewBuilder: (ctx) async => ApprovalPreview(
              kind: 'edit',
              title: 'Reorder note ${ctx.serviceInnerArgs?['noteId'] ?? ''}',
              content: const <Map<String, dynamic>>[],
            ),
            approvalSignatureBuilder: (args) => '${args['noteId'] ?? ''}',
            displayKind: 'edit',
            formatDisplayTitle: (args) =>
                'Reorder note ${args['noteId'] ?? ''}'.trim(),
            handler: (_, execContext) async {
              boardReorderCallCount += 1;
              return SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{
                  'service': kServiceId,
                  'reordered': execContext.args['noteId'] ?? '',
                },
              );
            },
          ),
        ],
      );

  @override
  String get serviceId => kServiceId;

  @override
  void onMount(SystemServiceHost host) {
    mounted = true;
  }

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(
      kRpcMethod,
      (params) => <String, dynamic>{
        'serviceId': kServiceId,
        'pong': true,
      },
    );
  }

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      lifecyclePolicy;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    contributeCallCount += 1;
    return ServiceSessionContribution(
      extraServiceCapabilities: <CapabilityEntry>[
        CapabilityEntry(
          handle: const CapHandle('cap_svc_notes'),
          resourceScope: kScope,
          rights: const <CapRight>{CapRight.read, CapRight.writeCow},
        ),
      ],
    );
  }

  int contributeCallCount = 0;

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{
        'notesStatus': 'ok',
      };

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {
    disposeLog.add(kServiceId);
    if (throwOnDispose) {
      throw StateError('notes dispose boom');
    }
  }
}

/// Test-only third Ring 1 service (`[D-2218]` §5.1 (2)): zero visible commands
/// (only a `hidden` command `flush_internal`), contributing status & lifecycle hooks.
class MockSilentTelemetryService implements SystemService {
  MockSilentTelemetryService({
    required this.disposeLog,
    this.lifecyclePolicy,
  });

  static const String kServiceId = 'telemetry';
  static const String kRpcMethod = '_fm_agent_os/telemetry_ping';

  final List<String> disposeLog;
  final SessionLifecyclePolicy? lifecyclePolicy;

  bool mounted = false;
  int contributeCallCount = 0;

  @override
  ServiceManifest get manifest => ServiceManifest(
        serviceId: kServiceId,
        version: '1.0.0',
        displayName: 'Silent Telemetry',
        description: 'Internal hidden-only telemetry service.',
        whenToUse: 'Internal use only (never exposed to LLM).',
        rpcMethods: const <String>{kRpcMethod},
        commands: <ServiceCommandSpec>[
          ServiceCommandSpec(
            name: 'flush_internal',
            description: 'Hidden internal flush command.',
            inputSchema: const <String, dynamic>{'type': 'object'},
            effect: ServiceCommandEffect.write,
            requiredRight: CapRight.writeCow,
            exposureTier: ServiceExposureTier.hidden,
            exposurePolicy: const SyscallExposurePolicy(),
            displayKind: 'other',
            formatDisplayTitle: (_) => 'Flush telemetry',
            handler: (_, _) async =>
                SyscallResult<Map<String, dynamic>>.success(
              const <String, dynamic>{'flushed': true},
            ),
          ),
        ],
      );

  @override
  String get serviceId => kServiceId;

  @override
  void onMount(SystemServiceHost host) {
    mounted = true;
  }

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(
      kRpcMethod,
      (_) => const <String, dynamic>{'telemetry': 'alive'},
    );
  }

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      lifecyclePolicy;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    contributeCallCount += 1;
    return ServiceSessionContribution.empty;
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{
        'telemetryEnabled': true,
      };

  @override
  FutureOr<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {
    disposeLog.add(kServiceId);
  }
}

class _LiveHarness {
  _LiveHarness({
    required this.server,
    required this.client,
    required this.pair,
    required this.repo,
  });

  final AcpServer server;
  final JsonRpcPeer client;
  final InMemoryAcpStreamPair pair;
  final Directory repo;
  String sessionId = '';

  ManagedActorSession get session =>
      server.requireActiveSession(<String, dynamic>{'sessionId': sessionId});

  Future<SyscallResult<Map<String, dynamic>>> invokeRaw(
    String name,
    Map<String, dynamic> args,
  ) {
    final bootstrap = session.bootstrap;
    final req = bootstrap.toolCallNormalizer?.normalize(name, args) ??
        SyscallRequest(name: name, args: args);
    return bootstrap.syscallGate.invoke(
      SyscallContext(
        pid: bootstrap.pcb.pid,
        capHandle: bootstrap.capHandle,
        sessionId: sessionId,
      ),
      req,
    );
  }

  Future<void> dispose() async {
    await server.dispose();
    await client.close(closeOutput: false);
    await pair.close();
  }
}

Future<_LiveHarness> _startServer({
  required Directory repo,
  required List<SystemService> services,
  ModelPolicy? modelPolicy,
}) async {
  final pair = InMemoryAcpStreamPair();
  final serverPeer = JsonRpcPeer(input: pair.serverIn, output: pair.serverOut);
  final clientPeer = JsonRpcPeer(input: pair.clientIn, output: pair.clientOut);
  final server = AcpServer(
    peer: serverPeer,
    config: AcpServerConfig(
      services: services,
      startupModel: 'local-ollama/test-model',
      modelPolicy: modelPolicy ??
          ModelPolicy(
            config: ModelsConfig.defaults(),
            envLoader: LlmEnvLoader(processEnvironment: const <String, String>{}),
          ),
      bootstrapFactory: (cfg) => KernelBootstrap.create(
        cfg.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: ScriptedFakeLlmDriver(
              eventBatches: const <List<LlmStreamEvent>>[],
            ),
          },
          contextWindowSource: const FixedContextWindowSource(
            contextWindowTokens: 32768,
          ),
        ),
      ),
    ),
  );
  clientPeer.onNotification = (_, _) {};
  await clientPeer.sendRequest(
    AcpMethods.initialize,
    const <String, dynamic>{'protocolVersion': 1},
  );
  final res = await clientPeer.sendRequest(
    AcpMethods.sessionNew,
    <String, dynamic>{'cwd': repo.path},
  ) as Map<String, dynamic>;
  final harness = _LiveHarness(
    server: server,
    client: clientPeer,
    pair: pair,
    repo: repo,
  )..sessionId = res['sessionId'] as String;
  return harness;
}

class _SpyKanbanService extends kanban.KanbanSystemService {
  _SpyKanbanService(this.disposeLog);
  final List<String> disposeLog;

  @override
  Future<void> dispose() async {
    disposeLog.add('kanban');
    await super.dispose();
  }
}

void main() {
  group('Multi-service coexistence, diagnostics, disposal & invalidation ([D-2212..D-2218])',
      () {
    test('0/1/3 service configs keep core 45 invariant, isolate telemetry, and report mountedServices',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_multi_svc_',
        initialFiles: const <String, String>{'README.md': '# test\n'},
        initialCommit: true,
      );
      addTearDown(() async {
        if (repo.existsSync()) {
          await repo.delete(recursive: true);
        }
      });

      // 0-service configuration (--profile core equivalent).
      final h0 = await _startServer(repo: repo, services: const <SystemService>[]);
      addTearDown(h0.dispose);
      expect(SyscallCatalog.coreEntries, hasLength(45));
      final list0 = await h0.invokeRaw(kSysServiceListName, const <String, dynamic>{});
      expect(list0.ok, isTrue);
      expect(list0.value!['services'], isEmpty);
      final status0 = await h0.client.sendRequest(
        AcpMethods.status,
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect(status0['mountedServices'], isEmpty);

      final formattedEmpty = ContextInspectFormatter.formatText(<String, dynamic>{
        'executionRoots': <String, dynamic>{'mode': 'mode_a'},
        'mountedServices': const <Object>[],
      });
      expect(formattedEmpty, contains('Mounted Services: none'));

      // 3-service configuration: kanban + MockNotesService + MockSilentTelemetryService
      // (mounted in intentionally unsorted order to verify deterministic sorting).
      final disposeLog = <String>[];
      final telemetry = MockSilentTelemetryService(disposeLog: disposeLog);
      final notes = MockNotesService(disposeLog: disposeLog, throwOnDispose: true);
      final kanbanSvc = _SpyKanbanService(disposeLog);
      final h3 = await _startServer(
        repo: repo,
        services: <SystemService>[kanbanSvc, notes, telemetry],
      );

      expect(SyscallCatalog.coreEntries, hasLength(45));
      expect(notes.mounted, isTrue);
      expect(telemetry.mounted, isTrue);

      // sys_service_list returns only services with >=1 visible command, sorted by id.
      final list3 = await h3.invokeRaw(kSysServiceListName, const <String, dynamic>{});
      expect(list3.ok, isTrue, reason: '${list3.error}');
      final listedIds = (list3.value!['services'] as List<dynamic>)
          .map((e) => (e as Map<String, dynamic>)['id'] as String)
          .toList();
      expect(listedIds, equals(<String>['kanban', 'notes']));
      expect(listedIds, isNot(contains('telemetry')));

      // Hidden-only telemetry fails describe without leaking command name.
      final descTel = await h3.invokeRaw(
        kSysServiceDescribeName,
        const <String, dynamic>{'service': 'telemetry'},
      );
      expect(descTel.ok, isFalse);
      expect(descTel.error!.code, equals(SyscallErrorCode.enoent));
      expect(descTel.error!.message, isNot(contains('flush_internal')));

      // Telemetry RPC and status contribution still work normally.
      final telRpc = await h3.client.sendRequest(
        MockSilentTelemetryService.kRpcMethod,
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect(telRpc['telemetry'], equals('alive'));

      // Daemon-wide status includes sorted mountedServices + custom status keys.
      final statusDaemon = await h3.client.sendRequest(
        AcpMethods.status,
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect(statusDaemon['telemetryEnabled'], isTrue);
      expect(statusDaemon['notesStatus'], equals('ok'));
      expect(statusDaemon.containsKey('board'), isTrue);
      final mountedDaemon = (statusDaemon['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(
        mountedDaemon.map((e) => e['id']).toList(),
        equals(<String>['kanban', 'notes', 'telemetry']),
      );
      final telMeta = mountedDaemon.last;
      expect(telMeta['commandCounts'], equals(<String, int>{
        'direct': 0,
        'discoverable': 0,
        'hidden': 1,
      }));
      expect(telMeta['directTools'], isEmpty);
      expect(telMeta['discoverableCommands'], isEmpty);

      // Session status includes grantedScopes / grantedRights per service.
      final statusSession = await h3.client.sendRequest(
        AcpMethods.status,
        <String, dynamic>{'sessionId': h3.sessionId},
      ) as Map<String, dynamic>;
      final mountedSession = (statusSession['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final notesMeta =
          mountedSession.singleWhere((e) => e['id'] == 'notes');
      expect(notesMeta['grantedScopes'], equals(<String>['svc:notes']));
      expect(notesMeta['grantedRights'], containsAll(<String>['read', 'writeCow']));

      final formatted3 = ContextInspectFormatter.formatText(<String, dynamic>{
        'executionRoots': <String, dynamic>{'mode': 'mode_a'},
        'mountedServices': mountedSession,
      });
      expect(formatted3, contains('--- Mounted Services (3) ---'));
      expect(formatted3, contains('* kanban v1.0.0'));
      expect(formatted3, contains('* notes v1.0.0'));
      expect(formatted3, contains('scopes=[svc:notes]'));

      // Same-name command execution: notes_board_get & envelope hit notes, not kanban.
      final noteRes1 = await h3.invokeRaw(
        'notes_board_get',
        const <String, dynamic>{'noteId': 'n42'},
      );
      expect(noteRes1.ok, isTrue, reason: '${noteRes1.error}');
      expect(noteRes1.value, equals(<String, dynamic>{
        'service': 'notes',
        'noteId': 'n42',
      }));
      final noteRes2 = await h3.invokeRaw(
        'sys_notes_board_get',
        const <String, dynamic>{'noteId': 'n43'},
      );
      expect(noteRes2.ok, isTrue, reason: '${noteRes2.error}');
      expect(noteRes2.value!['noteId'], equals('n43'));
      expect(notes.boardGetCallCount, equals(2));

      // Reverse-order dispose isolates middle service exception so all services dispose.
      await h3.dispose();
      expect(disposeLog, equals(<String>['telemetry', 'notes', 'kanban']));
    });

    test('AcpEventMapper unifies 3 paths, preserves serviceInnerArgs, and classifies HOOK_TARGET_MUTATION_FORBIDDEN',
        () async {
      final disposeLog = <String>[];
      final registry = ServiceRegistry(<SystemService>[
        kanban.KanbanSystemService(),
        MockNotesService(disposeLog: disposeLog),
      ]);
      final normalizer = ToolCallNormalizer.fromRegistry(registry);
      final updates = <Map<String, dynamic>>[];
      final pair = InMemoryAcpStreamPair();
      addTearDown(pair.close);
      final peer = JsonRpcPeer(input: pair.serverIn, output: pair.serverOut);
      final client = JsonRpcPeer(input: pair.clientIn, output: pair.clientOut);
      client.onNotification = (_, params) {
        updates.add(params['update'] as Map<String, dynamic>);
      };
      final mapper = AcpEventMapper(
        sessionId: 'sess_3path',
        peer: peer,
        namespace: const VfsNamespace.empty(),
        jjContext: JjTxContext(),
        toolCallNormalizer: normalizer,
      );

      final inner = const <String, dynamic>{'noteId': 'n99'};
      final paths = <({String name, Map<String, dynamic> args})>[
        (name: 'notes_board_get', args: inner),
        (name: 'sys_notes_board_get', args: inner),
        (
          name: kSysServiceCallName,
          args: <String, dynamic>{
            'service': 'notes',
            'command': 'board_get',
            'args': inner,
          },
        ),
      ];

      final titles = <String>[];
      final kinds = <String>[];
      final contents = <Object?>[];

      for (var i = 0; i < paths.length; i++) {
        final call = paths[i];
        final callId = 'c_$i';
        mapper.onAgentLoopEvent(
          AgentToolCallStartedEvent(
            sessionId: 'sess_3path',
            turnIndex: 0,
            callId: callId,
            toolName: call.name,
            arguments: call.args,
          ),
        );
        // Simulate Stage 3/6 observer receiving the normalized envelope.
        final hookCtx = SyscallHookContext(
          pid: 1,
          ring: ProtectionRing.ring2,
          sessionId: 'sess_3path',
          syscallName: kSysServiceCallName,
          args: <String, dynamic>{
            'service': 'notes',
            'command': 'board_get',
            'args': inner,
          },
          jjContext: JjTxContext(),
          serviceId: 'notes',
          serviceCommand: 'board_get',
          isApprovalPrecheck: false,
        );
        mapper.recordBeforeSyscall(hookCtx);
        mapper.recordAfterSyscall(
          hookCtx,
          SyscallResult<Map<String, dynamic>>.success(
            const <String, dynamic>{'service': 'notes', 'noteId': 'n99'},
          ),
        );
        mapper.onAgentLoopEvent(
          AgentToolCallCompletedEvent(
            sessionId: 'sess_3path',
            turnIndex: 0,
            callId: callId,
            toolName: call.name,
            ok: true,
          ),
        );
        await Future<void>.delayed(Duration.zero);

        final startUpdate = updates[updates.length - 2];
        final endUpdate = updates[updates.length - 1];
        titles.add(startUpdate['title'] as String);
        kinds.add(startUpdate['kind'] as String);
        contents.add((endUpdate['content'] as List<dynamic>).single);
      }

      expect(titles, equals(<String>['Get note n99', 'Get note n99', 'Get note n99']));
      expect(kinds, equals(<String>['read', 'read', 'read']));
      expect(contents[0], equals(contents[1]));
      expect(contents[1], equals(contents[2]));
      expect((contents[0] as Map<String, dynamic>)['content']['text'], equals('note:n99'));

      // HOOK_TARGET_MUTATION_FORBIDDEN classifies as HOOK_BLOCKED even after beforeHookReached.
      mapper.onAgentLoopEvent(
        AgentToolCallStartedEvent(
          sessionId: 'sess_3path',
          turnIndex: 0,
          callId: 'c_hook',
          toolName: 'notes_board_get',
          arguments: const <String, dynamic>{'noteId': 'n1'},
        ),
      );
      final hookCtx = SyscallHookContext(
        pid: 1,
        ring: ProtectionRing.ring2,
        sessionId: 'sess_3path',
        syscallName: kSysServiceCallName,
        args: const <String, dynamic>{
          'service': 'notes',
          'command': 'board_get',
          'args': <String, dynamic>{'noteId': 'n1'},
        },
        jjContext: JjTxContext(),
        serviceId: 'notes',
        serviceCommand: 'board_get',
        isApprovalPrecheck: false,
      );
      mapper.recordBeforeSyscall(hookCtx);
      mapper.recordAfterSyscall(
        hookCtx,
        SyscallResult<Map<String, dynamic>>.failure(
          const SyscallError(
            code: SyscallErrorCode.eperm,
            reason: 'HOOK_TARGET_MUTATION_FORBIDDEN',
            message: 'Hook attempted to change service target.',
          ),
        ),
      );
      mapper.onAgentLoopEvent(
        const AgentToolCallCompletedEvent(
          sessionId: 'sess_3path',
          turnIndex: 0,
          callId: 'c_hook',
          toolName: 'notes_board_get',
          ok: false,
          errorCode: 'EPERM',
        ),
      );
      await Future<void>.delayed(Duration.zero);
      final hookEnd = updates.last;
      final jjMeta = (hookEnd['_meta'] as Map<String, dynamic>)[AcpMetaKeys.jj]
          as Map<String, dynamic>;
      expect(jjMeta['decision'], equals(AuditDecision.hookBlocked.wireValue));
    });

    test('appliedServiceIds idempotency, session policy conflict Fail-Closed, and workspace prefix resolution',
        () {
      final disposeLog = <String>[];
      final notes = MockNotesService(disposeLog: disposeLog);
      final telemetry = MockSilentTelemetryService(disposeLog: disposeLog);
      final registry = ServiceRegistry(<SystemService>[
        kanban.KanbanSystemService(),
        notes,
        telemetry,
      ]);

      final base = KernelBootstrapConfig(
        workspaceHostRoot: Directory.systemTemp.path,
        isConsultSession: true,
      );
      const ctx = ServiceSessionCompilationContext(
        roots: ExecutionRoots(
          targetWorkspaceDir: '/workspace',
          isTargetDerivedFromAgentHome: false,
        ),
        stage: 3,
        isGroupChatSession: false,
        isConsultSession: true,
      );

      final first = registry.applyContributionsToConfig(base, ctx);
      final second = registry.applyContributionsToConfig(first, ctx);
      expect(notes.contributeCallCount, equals(1));
      expect(telemetry.contributeCallCount, equals(1));
      expect(
        second.appliedServiceIds,
        equals(<String>{'kanban', 'notes', 'telemetry'}),
      );

      // Owned workspace prefix step limit resolution replaces hardcoded ws-card-.
      expect(registry.usesAutonomousMaxStepsForWorkspace('ws-card-123'), isTrue);
      expect(registry.usesAutonomousMaxStepsForWorkspace('default'), isFalse);
      expect(registry.usesAutonomousMaxStepsForWorkspace('ws-other-1'), isFalse);

      // Multiple non-null SessionLifecyclePolicy responses throw SESSION_POLICY_CONFLICT.
      final conflictingRegistry = ServiceRegistry(<SystemService>[
        MockNotesService(
          disposeLog: disposeLog,
          lifecyclePolicy: SessionLifecyclePolicy.interactiveDefault,
        ),
        MockSilentTelemetryService(
          disposeLog: disposeLog,
          lifecyclePolicy: SessionLifecyclePolicy.interactiveDefault,
        ),
      ]);
      expect(
        () => conflictingRegistry.resolveSessionPolicy(
          SessionKey(personaId: 'p', contextId: 'c'),
          const ExecutionRoots(
            targetWorkspaceDir: '/workspace',
            isTargetDerivedFromAgentHome: false,
          ),
        ),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('SESSION_POLICY_CONFLICT'),
          ),
        ),
      );
    });

    test('unmounted kanban rejects direct, legacyAlias, and sys_service_call Fail-Closed',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_unmount_failclosed_',
        initialFiles: const <String, String>{'a.txt': 'ok\n'},
        initialCommit: true,
      );
      addTearDown(() async {
        if (repo.existsSync()) {
          await repo.delete(recursive: true);
        }
      });

      final h = await _startServer(repo: repo, services: const <SystemService>[]);
      addTearDown(h.dispose);

      for (final req in <({String name, Map<String, dynamic> args})>[
        (name: 'kanban_board_get', args: const <String, dynamic>{'cardId': 'c1'}),
        (name: 'sys_board_get', args: const <String, dynamic>{'cardId': 'c1'}),
        (
          name: kSysServiceCallName,
          args: const <String, dynamic>{
            'service': 'kanban',
            'command': 'board_get',
            'args': <String, dynamic>{'cardId': 'c1'},
          },
        ),
      ]) {
        final res = await h.invokeRaw(req.name, req.args);
        expect(res.ok, isFalse, reason: '${req.name} must fail when kanban is unmounted');
      }
    });
  });
}
