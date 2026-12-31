import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_observer/agent_observer.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Minimal custom [SystemService] used to test `_ScopedSystemServiceHost`
/// topic ownership enforcement and `serviceStatus` deep-merging ([D-2402], [D-2409]).
final class _ProbeService implements SystemService {
  _ProbeService({required this.id, this.extraStatus});

  final String id;
  final Map<String, dynamic>? extraStatus;

  SystemEventPort? capturedEventBus;
  SystemEventSubscription? subscription;
  final List<SystemEvent> received = <SystemEvent>[];
  bool disposed = false;

  @override
  ServiceManifest get manifest => ServiceManifest(
        serviceId: id,
        version: '1.0.0',
        displayName: 'Probe $id',
        description: 'Test probe service.',
        whenToUse: 'Tests only.',
        commands: const <ServiceCommandSpec>[],
        ownedSessionKeyPrefixes: const <String>{},
        ownedWorkspacePrefixes: const <String>{},
        botHomeReadOnlySubpaths: const <String>[],
        botHomeWritableExceptions: const <String>[],
        usesServiceMaxStepsForOwnedWorkspaces: false,
        rpcMethods: const <String>{},
        rpcNotifications: const <String>{},
      );

  @override
  String get serviceId => id;

  @override
  void onMount(SystemServiceHost host) {
    capturedEventBus = host.eventBus;
    subscription = host.eventBus.subscribe('*', received.add);
  }

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {}

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) =>
      ServiceSessionContribution.empty;

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) {
    if (extraStatus == null) {
      return const <String, dynamic>{};
    }
    return <String, dynamic>{
      'serviceStatus': <String, dynamic>{id: extraStatus},
    };
  }

  @override
  bool hasActiveBotHomeJobs(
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
    disposed = true;
    subscription?.cancel();
  }
}

Future<({AcpServer server, JsonRpcPeer client, String sessionId})>
    _startServer({
  required String botHomePath,
  required AcpServerConfig config,
}) async {
  final pair = InMemoryAcpStreamPair();
  final server = AcpServer(
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    config: config,
  );
  final client = JsonRpcPeer(
    input: pair.clientIn,
    output: pair.clientOut,
    onRequest: (method, params) async {
      throw JsonRpcException(
        JsonRpcErrorCodes.methodNotFound,
        'Unhandled client request: $method',
      );
    },
  );
  addTearDown(() async {
    await server.dispose();
    await client.close();
    await pair.close();
  });

  final newRes = await client.sendRequest(
    'session/new',
    <String, dynamic>{
      'cwd': botHomePath,
      'mcpServers': const <Object>[],
      '_meta': <String, dynamic>{
        'fm_agent_os/agentHomeDir': botHomePath,
        'fm_agent_os/personaId': 'default',
        'fm_agent_os/contextId': 'chat:direct:default',
      },
    },
  ) as Map<String, dynamic>;

  return (
    server: server,
    client: client,
    sessionId: newRes['sessionId'] as String,
  );
}

void main() {
  group('Observer integration & ScopedSystemServiceHost [D-2402][D-2404][D-2409]', () {
    test('mounts observer by default with 0 commands and 0 Segment 0 token delta', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_obs_def_',
        initialFiles: <String, String>{'SOUL.md': '# Observer Bot\n'},
        initialCommit: true,
      );
      final bus = SystemEventBus();
      addTearDown(bus.dispose);

      final started = await _startServer(
        botHomePath: botHome.path,
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          eventBus: bus,
        ),
      );

      final observer = started.server.findService<ObserverSystemService>();
      expect(observer, isNotNull);
      expect(observer!.manifest.commands, isEmpty);

      final status = await started.client.sendRequest(
        AcpMethods.status,
        <String, dynamic>{'sessionId': started.sessionId},
      ) as Map<String, dynamic>;
      final mountedReport = (status['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final obsReport =
          mountedReport.singleWhere((e) => e['id'] == 'observer');
      expect(obsReport['directTools'], isEmpty);
      expect(obsReport['commandCounts'], equals(<String, int>{
        'direct': 0,
        'discoverable': 0,
        'hidden': 0,
      }));
      expect(obsReport['estimatedSegment0Tokens'], 0);
      expect(obsReport['estimatedToolSchemaTokens'], 0);
      expect(obsReport['estimatedServiceIndexTokens'], 0);

      // Publish synthetic events across kernel & Ring 1 prefixes on shared bus.
      expect(
        bus.publishKernel('kernel.llm.io', <String, dynamic>{
          'sessionId': started.sessionId,
          'personaId': 'default',
          'promptTokens': 120,
          'completionTokens': 30,
          'totalTokens': 150,
          'cachedTokens': 60,
          'cacheHitRate': 0.5,
        }),
        isTrue,
      );
      expect(
        bus.publishKernel('kernel.syscall.audited', <String, dynamic>{
          'sessionId': started.sessionId,
          'personaId': 'default',
          'syscallName': 'fs_read',
          'ok': false,
          'errorCode': 'INVALID_ARGS',
          'durationMs': 5,
        }),
        isTrue,
      );
      expect(
        bus.publishKernel('kernel.turn.completed', <String, dynamic>{
          'sessionId': started.sessionId,
          'personaId': 'default',
          'turnIndex': 1,
          'ok': true,
          'steps': 2,
          'toolCallsExecuted': 1,
        }),
        isTrue,
      );

      final daemonStatus = await started.client.sendRequest(
        AcpMethods.status,
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      final serviceStatus =
          daemonStatus['serviceStatus'] as Map<String, dynamic>;
      final obsStatus = serviceStatus['observer'] as Map<String, dynamic>;
      expect(obsStatus['llmCalls'], 1);
      expect(obsStatus['totalTokens'], 150);
      expect(obsStatus['syscallTotal'], 1);
      expect(obsStatus['invalidArgsCount'], 1);
      expect(obsStatus['invalidArgsRate'], 1.0);
      expect(obsStatus['turnsCompleted'], 1);

      // Verify /observer summary & reset CLI slash commands.
      final out = StringBuffer();
      final cliState = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: botHome.path,
        agentHomeDir: botHome.path,
      )..sessionId = started.sessionId;
      final renderer = CliSessionRenderer(out: out, useColor: false);
      final slash = CliSlashCommandHandler(
        out: out,
        peer: started.client,
        state: cliState,
        renderer: renderer,
        permissionHandler: CliPermissionHandler(
          out: out,
          policy: CliPermissionPolicy.parse('interactive'),
          renderer: renderer,
        ),
      );

      final sumAction = await slash.tryHandle('/observer');
      expect(sumAction, isNotNull);
      expect(sumAction!.failed, isFalse);
      expect(out.toString(), contains('[Observer Summary]'));
      expect(out.toString(), contains('tokens=150'));
      expect(out.toString(), contains('invalidArgs=1 (100.0%)'));

      out.clear();
      final resetAction = await slash.tryHandle('/observer reset');
      expect(resetAction, isNotNull);
      expect(resetAction!.failed, isFalse);
      expect(out.toString(), contains('[Observer] Telemetry counters reset.'));

      final afterReset = await started.client.sendRequest(
        ObserverRpcMethods.summary,
        const <String, dynamic>{},
      ) as Map<String, dynamic>;
      final totals = afterReset['totals'] as Map<String, dynamic>;
      expect(totals['llmCalls'], 0);
      expect(totals['totalTokens'], 0);
      expect(totals['syscallTotal'], 0);
      expect(totals['invalidArgsRate'], 0.0);
    });

    test('enforces ScopedSystemServiceHost ownership and deep-merges serviceStatus', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_obs_scope_',
        initialFiles: <String, String>{'SOUL.md': '# Scoped Bot\n'},
        initialCommit: true,
      );
      final bus = SystemEventBus();
      addTearDown(bus.dispose);

      SystemEventBus? capturedSessionBus;
      final probeA = _ProbeService(
        id: 'probe_a',
        extraStatus: <String, dynamic>{'healthy': true},
      );
      final started = await _startServer(
        botHomePath: botHome.path,
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          eventBus: bus,
          extraServices: <SystemService>[probeA],
          bootstrapFactory: (cfg) {
            capturedSessionBus = cfg.eventBus;
            return KernelBootstrap.create(cfg);
          },
        ),
      );

      expect(probeA.capturedEventBus, isNotNull);
      expect(probeA.capturedEventBus!.sourceServiceId, 'probe_a');

      // Cannot spoof kernel.* or another service's prefix.
      expect(
        () => probeA.capturedEventBus!.publish(
          'kernel.turn.completed',
          const <String, dynamic>{},
        ),
        throwsA(isA<ArgumentError>()),
      );
      expect(
        () => probeA.capturedEventBus!.publish(
          'kanban.card_created',
          const <String, dynamic>{},
        ),
        throwsA(isA<ArgumentError>()),
      );

      // Own prefix succeeds and is visible to peer subscribers.
      expect(
        probeA.capturedEventBus!.publish(
          'probe_a.ping',
          const <String, dynamic>{'ok': true},
        ),
        isTrue,
      );
      expect(probeA.received.map((e) => e.topic), contains('probe_a.ping'));

      // Both probe_a and observer coexist under serviceStatus without overwrite.
      final status = await started.client.sendRequest(
        AcpMethods.status,
        <String, dynamic>{'sessionId': started.sessionId},
      ) as Map<String, dynamic>;
      final serviceStatus = status['serviceStatus'] as Map<String, dynamic>;
      expect(serviceStatus.containsKey('probe_a'), isTrue);
      expect(serviceStatus.containsKey('observer'), isTrue);
      expect(serviceStatus['probe_a'], equals(<String, dynamic>{'healthy': true}));

      // Shared session bootstrap config carries the single SystemEventBus.
      expect(capturedSessionBus, same(bus));
    });

    test('--disable-service observer fails closed with -32601 and keeps other services healthy', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_obs_off_',
        initialFiles: <String, String>{'SOUL.md': '# Disabled Observer Bot\n'},
        initialCommit: true,
      );
      final resolved = ServiceProfileResolver.resolveFromArgs(
        const <String>['--profile', 'full', '--disable-service', 'observer'],
      );
      expect(
        resolved.enabledServiceIds,
        equals(<String>[
          'auto_approval',
          'conference',
          'decision',
          'growth',
          'kanban',
          'mcp_hub',
          'shared_board',
          'tool_assist',
          'verification',
        ]),
      );

      final started = await _startServer(
        botHomePath: botHome.path,
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          enabledServiceIds: resolved.enabledServiceIdSet,
        ),
      );

      expect(started.server.findService<ObserverSystemService>(), isNull);

      // Existing services remain reachable.
      final boardRes = await started.client.sendRequest(
        AcpMethods.sharedBoardList,
        <String, dynamic>{
          'sessionId': started.sessionId,
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
        },
      );
      expect(boardRes, isA<Map<String, dynamic>>());

      // Observer RPC fails closed with -32601.
      await expectLater(
        started.client.sendRequest(
          ObserverRpcMethods.summary,
          const <String, dynamic>{},
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => e.code,
            'code',
            JsonRpcErrorCodes.methodNotFound,
          ),
        ),
      );

      // CLI /observer reports unmounted message and failed: true.
      final out = StringBuffer();
      final cliState = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: botHome.path,
        agentHomeDir: botHome.path,
      )..sessionId = started.sessionId;
      final renderer = CliSessionRenderer(out: out, useColor: false);
      final slash = CliSlashCommandHandler(
        out: out,
        peer: started.client,
        state: cliState,
        renderer: renderer,
        permissionHandler: CliPermissionHandler(
          out: out,
          policy: CliPermissionPolicy.parse('interactive'),
          renderer: renderer,
        ),
      );
      final action = await slash.tryHandle('/observer');
      expect(action, isNotNull);
      expect(action!.failed, isTrue);
      expect(out.toString(), contains('Observer service is not mounted.'));
    });
  });
}
