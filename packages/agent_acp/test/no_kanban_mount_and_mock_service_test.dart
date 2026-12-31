// WP-3A-2g / [D-2010] §6.6, [D-2011]: `--no-kanban` (non-mounted Kanban)
// Fail-Closed behaviour and mock second `SystemService` mounting.
//
// Patterns reused from existing ACP tests in this directory:
// - `InMemoryAcpStreamPair` + client/server `JsonRpcPeer` wiring and the
//   `session/new` -> `session/prompt` flow: `acp_server_test.dart`.
// - `ScriptedFakeLlmDriver` / `FixedContextWindowSource` /
//   `initTempJjRepo` from `test/support/acp_test_support.dart`, with the
//   `cfg.copyWith(llmDrivers: ...)` bootstrap factory shape used by
//   `cli_kanban_and_shared_board_test.dart`.
// - `_MockRpcPeer extends JsonRpcPeer` (throwing `sendRequest` fake) from
//   `cli_personas_history_workspace_test.dart` for the CLI Fail-Closed case.
// - Direct `SyscallGate.invoke` with `SyscallContext(pid: pcb.pid,
//   capHandle: bootstrap.capHandle, ...)` mirrors `VcsRpcHandlers` in
//   `lib/src/server/vcs_rpc_handlers.dart`.
// - Segment 0 `leadToolSchemas` are read from the live bootstrap pinned
//   instruction (`bootstrap.pcb.memory.systemSegment.pinned.tools`), the
//   same list `ContextInspectionReport.leadToolSchemas` mirrors offline.
import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_kanban_and_board_commands.dart';
import 'package:agent_acp/src/cli/cli_mode_and_session_state.dart';
import 'package:agent_acp/src/cli/cli_vcs_and_growth_commands.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// The seven Kanban / stacked-task syscalls contributed by the mounted
/// `KanbanSystemService` ([D-2014]); none may leak when unmounted.
const _kanbanSyscallNames = <String>{
  'sys_dispatch_card',
  'sys_board_list',
  'sys_board_get',
  'sys_board_update',
  'sys_board_reorder',
  'sys_board_transition',
  'sys_task_stack',
};

/// All 20 Ring 1 Kanban RPC methods (`board_*` 15 + `stack_*` 5).
const _kanbanRpcMethodNames = <String>[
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
  kanban.KanbanRpcMethods.stackList,
  kanban.KanbanRpcMethods.stackCreate,
  kanban.KanbanRpcMethods.stackUpdate,
  kanban.KanbanRpcMethods.stackEdit,
  kanban.KanbanRpcMethods.stackSync,
];

/// Live `AcpServer` + in-memory client peer with one materialized session.
class _Harness {
  _Harness({
    required this.server,
    required this.client,
    required this.pair,
    required this.repo,
    required this.updates,
  });

  final AcpServer server;
  final JsonRpcPeer client;
  final InMemoryAcpStreamPair pair;
  final Directory repo;
  final List<Map<String, dynamic>> updates;

  String sessionId = '';
  bool _disposed = false;

  /// Segment 0 tool names of the live session bootstrap ([D-2010]).
  Set<String> get leadToolNames {
    final managed = server.requireActiveSession(
      <String, dynamic>{'sessionId': sessionId},
    );
    return managed.bootstrap.pcb.memory.systemSegment.pinned.tools
        .map((tool) => tool.name)
        .toSet();
  }

  Future<void> dispose() async {
    if (_disposed) {
      return;
    }
    _disposed = true;
    await server.dispose();
    await client.close();
    await pair.close();
  }
}

/// Starts an `AcpServer` over [InMemoryAcpStreamPair], runs `initialize`
/// and a Single-Mode `session/new` against [repo], and registers teardown.
Future<_Harness> _startHarness({
  required Directory repo,
  required AcpServerConfig config,
}) async {
  final pair = InMemoryAcpStreamPair();
  final server = AcpServer(
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    config: config,
  );
  final updates = <Map<String, dynamic>>[];
  final client = JsonRpcPeer(
    input: pair.clientIn,
    output: pair.clientOut,
    onNotification: (method, params) {
      if (method == 'session/update') {
        updates.add(Map<String, dynamic>.from(params['update'] as Map));
      }
    },
    onRequest: (method, params) async {
      if (method == 'session/request_permission') {
        return const <String, dynamic>{
          'outcome': <String, dynamic>{
            'outcome': 'selected',
            'optionId': 'allow_once',
          },
        };
      }
      throw JsonRpcException(
        JsonRpcErrorCodes.methodNotFound,
        'Unhandled client request: $method',
      );
    },
  );
  final harness = _Harness(
    server: server,
    client: client,
    pair: pair,
    repo: repo,
    updates: updates,
  );
  addTearDown(harness.dispose);

  await client.sendRequest('initialize', const <String, dynamic>{
    'protocolVersion': 1,
  });
  final newRes = await client.sendRequest('session/new', <String, dynamic>{
    'cwd': repo.path,
    'mcpServers': const <Object>[],
  }) as Map<String, dynamic>;
  harness.sessionId = newRes['sessionId'] as String;
  return harness;
}

/// Invokes [name] directly on the live session's `SyscallGate`, mirroring
/// the `VcsRpcHandlers` invocation shape.
Future<SyscallResult<Map<String, dynamic>>> _invokeSyscall(
  _Harness harness,
  String name, [
  Map<String, dynamic> args = const <String, dynamic>{},
]) {
  final managed = harness.server.requireActiveSession(
    <String, dynamic>{'sessionId': harness.sessionId},
  );
  final bootstrap = managed.bootstrap;
  return bootstrap.syscallGate.invoke(
    SyscallContext(
      pid: bootstrap.pcb.pid,
      capHandle: bootstrap.capHandle,
      sessionId: harness.sessionId,
    ),
    SyscallRequest(name: name, args: args),
  );
}

/// Matcher for the Fail-Closed `-32602` / `EINVAL:TASK_SERVICE_NOT_MOUNTED`
/// rejection ([D-2010] §6.3).
Matcher _throwsTaskServiceNotMounted() {
  return throwsA(
    isA<JsonRpcException>()
        .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
        .having(
          (e) => e.message,
          'message',
          contains('EINVAL: TASK_SERVICE_NOT_MOUNTED'),
        )
        .having(
          (e) => '${e.data}',
          'data',
          contains('TASK_SERVICE_NOT_MOUNTED'),
        ),
  );
}

/// Current `jj` operation id of [repo] (side-effect witness).
String _headOpId(Directory repo) {
  final res = runJjSync(repo.path, const <String>[
    'op',
    'log',
    '--no-graph',
    '--limit',
    '1',
    '--ignore-working-copy',
    '-T',
    'self.id()',
  ]);
  return res.stdout.toString().trim();
}

/// Minimal recording `SystemService` used to observe mount/dispose order.
class _RecordingSystemService implements SystemService {
  _RecordingSystemService(this._id, this._disposeLog);

  final String _id;
  final List<String> _disposeLog;

  bool mounted = false;

  @override
  ServiceManifest get manifest => ServiceManifest(
        serviceId: _id,
        version: '1.0.0',
        description: 'Recording mock service ($_id).',
        whenToUse: 'Recording lifecycle order in tests.',
      );

  @override
  String get serviceId => _id;

  @override
  void onMount(SystemServiceHost host) {
    mounted = true;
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
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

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
    _disposeLog.add(_id);
  }
}

/// Mock second Ring 1 service (`WP-3A-2g` (d)): one `svc:echo_test`-scoped
/// syscall, one extension RPC, and one display descriptor, mounted without
/// any core changes through `AcpServerConfig.services`.
class EchoTestSystemService implements SystemService {
  EchoTestSystemService({List<String>? disposeLog}) : _disposeLog = disposeLog;

  static const String kServiceId = 'echo_test';
  static const String kRequiredScope = 'svc:echo_test';
  static const String kSyscallName = 'sys_echo_test';
  static const String kRpcMethod = '_fm_agent_os/echo_test';

  final List<String>? _disposeLog;

  bool mounted = false;
  bool disposed = false;
  SystemServiceHost? host;

  @override
  ServiceManifest get manifest => ServiceManifest(
        serviceId: kServiceId,
        version: '1.0.0',
        description: 'Echoes the supplied message (mock Ring 1 service).',
        whenToUse: 'Echoing test messages.',
        rpcMethods: const <String>{kRpcMethod},
        commands: <ServiceCommandSpec>[
          ServiceCommandSpec(
            name: 'echo',
            description: 'Echoes the supplied message (mock Ring 1 service).',
            inputSchema: const <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'message': <String, dynamic>{'type': 'string'},
              },
              'required': <String>['message'],
            },
            example: const <String, dynamic>{'message': 'hello'},
            effect: ServiceCommandEffect.read,
            requiredRight: CapRight.read,
            exposureTier: ServiceExposureTier.direct,
            exposurePolicy: const SyscallExposurePolicy(),
            legacyAliases: const <String>[kSyscallName],
            displayKind: 'other',
            formatDisplayTitle: (_) => 'Echo test',
            handler: (_, execContext) async =>
                SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{
                'echo': execContext.args['message'] ?? '',
                'serviceId': kServiceId,
              },
            ),
          ),
        ],
      );

  @override
  String get serviceId => kServiceId;

  @override
  void onMount(SystemServiceHost host) {
    mounted = true;
    this.host = host;
  }

  @override
  void registerRpcRoutes(ServiceRpcRegistrar registrar) {
    registrar.registerRequest(
      kRpcMethod,
      (params) => <String, dynamic>{
        'echo': params['message'] ?? '',
        'serviceId': kServiceId,
      },
    );
  }

  @override
  SessionLifecyclePolicy? resolveSessionPolicy(
    SessionKey sessionKey,
    ExecutionRoots roots,
  ) =>
      null;

  @override
  ServiceSessionContribution contributeToSession(
    ServiceSessionCompilationContext ctx,
  ) {
    return ServiceSessionContribution(
      extraServiceCapabilities: <CapabilityEntry>[
        CapabilityEntry(
          handle: const CapHandle('cap_svc_echo_test'),
          resourceScope: kRequiredScope,
          rights: const <CapRight>{CapRight.read},
        ),
      ],
    );
  }

  @override
  Map<String, dynamic> contributeStatus({ManagedActorSession? session}) =>
      const <String, dynamic>{};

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
    disposed = true;
    _disposeLog?.add(kServiceId);
  }
}

/// `JsonRpcPeer` fake whose every request fails with `-32601`, mirroring
/// `_MockRpcPeer` in `cli_personas_history_workspace_test.dart`.
class _MethodNotFoundPeer extends JsonRpcPeer {
  _MethodNotFoundPeer()
    : super(input: const Stream<List<int>>.empty(), output: _NullStreamSink());

  final List<String> requestedMethods = <String>[];

  @override
  Future<Object?> sendRequest(
    String method,
    Map<String, dynamic>? params, {
    Duration? timeout,
    Future<void>? onCancel,
    bool Function()? isCancelled,
    FutureOr<void> Function(Object requestId)? onCancelledNotify,
  }) async {
    requestedMethods.add(method);
    throw JsonRpcException(
      JsonRpcErrorCodes.methodNotFound,
      'Method not found: $method',
    );
  }
}

class _NullStreamSink implements StreamSink<List<int>> {
  @override
  void add(List<int> event) {}

  @override
  void addError(Object error, [StackTrace? stackTrace]) {}

  @override
  Future<void> addStream(Stream<List<int>> stream) async {}

  @override
  Future<void> close() async {}

  @override
  Future<void> get done async {}
}

void main() {
  group('WP-3A-2g no-kanban mount ([D-2010] §6.6, [D-2011])', () {
    test(
      '(a) enableKanban:false mounts observer and shared_board and services:[] mounts '
      'none; both hide the Kanban six from Segment 0 leadToolSchemas',
      () async {
        final repo = initTempJjRepo(
          prefix: 'fm_no_kanban_seg0_',
          initialFiles: const <String, String>{'hello.txt': 'hello v1\n'},
          initialCommit: true,
        );
        final configs = <String, ({AcpServerConfig config, List<String> expectedServiceIds})>{
          'enableKanban:false': (
            config: const AcpServerConfig(
              enableKanban: false,
              startupModel: 'local-ollama/test-model',
            ),
            // Step 4 / Step 2-1 ([REQ-05], [D-2511], [D-2713]): shared_board, observer,
            // growth, and conference are included in the default mount (mount order);
            // enableKanban:false excludes only kanban.
            expectedServiceIds: const <String>[
              'shared_board',
              'observer',
              'growth',
              'conference',
              'mcp_hub',
              'decision',
              'tool_assist',
              'auto_approval',
              'verification',
            ],
          ),
          'services:[]': (
            config: const AcpServerConfig(
              services: <SystemService>[],
              startupModel: 'local-ollama/test-model',
            ),
            expectedServiceIds: const <String>[],
          ),
        };

        for (final entry in configs.entries) {
          final harness = await _startHarness(
            repo: repo,
            config: entry.value.config,
          );
          expect(
            harness.server.mountedServices.map((s) => s.serviceId).toList(),
            equals(entry.value.expectedServiceIds),
            reason:
                '${entry.key} must mount ${entry.value.expectedServiceIds}',
          );
          expect(
            harness.server.findService<kanban.KanbanSystemService>(),
            isNull,
            reason: '${entry.key} must not mount KanbanSystemService',
          );
          final toolNames = harness.leadToolNames;
          expect(
            toolNames.intersection(_kanbanSyscallNames),
            isEmpty,
            reason: '${entry.key}: Segment 0 leaked '
                '${toolNames.intersection(_kanbanSyscallNames)}',
          );
          expect(
            toolNames,
            containsAll(<String>['sys_read_lines', 'sys_write_file']),
            reason: '${entry.key}: core tools must remain in Segment 0',
          );
          await harness.dispose();
        }
      },
    );

    test(
      '(b) direct Kanban syscalls are UNKNOWN_SYSCALL, board_*/stack_* RPCs '
      'are -32601, and taskId-bound core RPCs are '
      '-32602 TASK_SERVICE_NOT_MOUNTED with zero side effects',
      () async {
        final repo = initTempJjRepo(
          prefix: 'fm_no_kanban_rpc_',
          initialFiles: const <String, String>{'hello.txt': 'hello v1\n'},
          initialCommit: true,
        );
        final fakeLlm = ScriptedFakeLlmDriver();
        final harness = await _startHarness(
          repo: repo,
          config: AcpServerConfig(
            enableKanban: false,
            startupModel: 'local-ollama/test-model',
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
        final sessionId = harness.sessionId;
        final opBefore = _headOpId(repo);

        // Direct syscall calls: Stage 1 definition lookup fails closed.
        const kanbanSyscalls = <String>[
          'sys_dispatch_card',
          'sys_board_list',
          'sys_board_get',
          'sys_board_update',
          'sys_board_reorder',
          'sys_board_transition',
          'sys_task_stack',
        ];
        for (final name in kanbanSyscalls) {
          final res = await _invokeSyscall(harness, name);
          expect(res.ok, isFalse, reason: name);
          expect(res.error?.code, SyscallErrorCode.einval, reason: name);
          expect(res.error?.reason, 'UNKNOWN_SYSCALL', reason: name);
        }

        // Extension RPCs are not registered at all: -32601 for all 19.
        for (final method in _kanbanRpcMethodNames) {
          await expectLater(
            harness.client.sendRequest(method, <String, dynamic>{
              'sessionId': sessionId,
            }),
            throwsA(
              isA<JsonRpcException>()
                  .having(
                    (e) => e.code,
                    'code',
                    JsonRpcErrorCodes.methodNotFound,
                  )
                  .having(
                    (e) => e.message,
                    'message',
                    contains('Method not found'),
                  ),
            ),
            reason: method,
          );
        }

        // Session status carries no Kanban 'board' contribution.
        final status =
            await harness.client.sendRequest(AcpMethods.status, <String, dynamic>{
                  'sessionId': sessionId,
                })
                as Map<String, dynamic>;
        expect(status.containsKey('board'), isFalse);

        // taskId-bound core RPCs fail closed before any side effect.
        await expectLater(
          harness.client.sendRequest('session/prompt', <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'do the task'},
            ],
            '_meta': <String, dynamic>{AcpMetaKeys.taskId: 'card_test_1'},
          }),
          _throwsTaskServiceNotMounted(),
        );
        expect(
          fakeLlm.requests,
          isEmpty,
          reason: 'rejected taskId prompt must never reach the LLM',
        );

        await expectLater(
          harness.client.sendRequest(AcpMethods.jjDiff, <String, dynamic>{
            'sessionId': sessionId,
            'taskId': 'card_test_1',
          }),
          _throwsTaskServiceNotMounted(),
        );
        await expectLater(
          harness.client.sendRequest(AcpMethods.txSquash, <String, dynamic>{
            'sessionId': sessionId,
            'taskId': 'card_test_1',
            'message': 'must not squash',
          }),
          _throwsTaskServiceNotMounted(),
        );
        await expectLater(
          harness.client.sendRequest(AcpMethods.signal, <String, dynamic>{
            'sessionId': sessionId,
            'signal': 'SIGKILL',
            'taskId': 'card_test_1',
          }),
          _throwsTaskServiceNotMounted(),
        );

        expect(
          _headOpId(repo),
          equals(opBefore),
          reason: 'fail-closed rejections must not mutate the jj repo',
        );
      },
    );

    test(
      '(c) Single-mode core flow works without Kanban mounted: '
      'session/new -> session/prompt with sys_read_lines/sys_write_file',
      () async {
        final repo = initTempJjRepo(
          prefix: 'fm_no_kanban_core_',
          initialFiles: const <String, String>{'hello.txt': 'hello v1\n'},
          initialCommit: true,
        );

        var step = 0;
        final fakeLlm = ScriptedFakeLlmDriver(
          onChat: (request, cancelToken) {
            final current = step++;
            if (current == 0) {
              return <LlmStreamEvent>[
                LlmToolCallEvent(
                  LlmToolCallSpec(
                    id: 'call_1',
                    name: 'sys_read_lines',
                    arguments: const <String, dynamic>{
                      'path': '/workspace/hello.txt',
                    },
                  ),
                ),
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'call_1',
                      name: 'sys_read_lines',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/hello.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (current == 1) {
              return <LlmStreamEvent>[
                LlmToolCallEvent(
                  LlmToolCallSpec(
                    id: 'call_2',
                    name: 'sys_write_file',
                    arguments: const <String, dynamic>{
                      'path': '/workspace/added.txt',
                      'content': 'added by agent\n',
                    },
                  ),
                ),
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'call_2',
                      name: 'sys_write_file',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/added.txt',
                        'content': 'added by agent\n',
                      },
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              const LlmTextDelta('Done writing added.txt.'),
              makeLlmDoneEvent(content: 'Done writing added.txt.'),
            ];
          },
        );

        final harness = await _startHarness(
          repo: repo,
          config: AcpServerConfig(
            enableKanban: false,
            startupModel: 'local-ollama/test-model',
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

        final promptRes =
            await harness.client.sendRequest('session/prompt', <String, dynamic>{
                  'sessionId': harness.sessionId,
                  'prompt': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'type': 'text',
                      'text': 'Read hello and create added.txt',
                    },
                  ],
                })
                as Map<String, dynamic>;
        expect(promptRes['stopReason'], equals('end_turn'));

        final added = File(p.join(repo.path, 'added.txt'));
        expect(added.existsSync(), isTrue);
        expect(added.readAsStringSync(), equals('added by agent\n'));

        final completedToolUpdates = harness.updates.where(
          (u) =>
              u['sessionUpdate'] == 'tool_call_update' &&
              u['status'] == 'completed',
        );
        expect(
          completedToolUpdates.length,
          greaterThanOrEqualTo(2),
          reason:
              'sys_read_lines and sys_write_file must both complete: '
              '${harness.updates}',
        );
      },
    );

    test(
      '(d) EchoTestSystemService mounts via services:[...] with no core '
      'changes; its syscall and RPC work and dispose runs',
      () async {
        final repo = initTempJjRepo(
          prefix: 'fm_mock_echo_',
          initialFiles: const <String, String>{'hello.txt': 'hello v1\n'},
          initialCommit: true,
        );
        final disposeLog = <String>[];
        final echo = EchoTestSystemService(disposeLog: disposeLog);
        final harness = await _startHarness(
          repo: repo,
          config: AcpServerConfig(
            services: <SystemService>[echo],
            startupModel: 'local-ollama/test-model',
          ),
        );

        expect(echo.mounted, isTrue);
        expect(echo.host, isA<SystemServiceHost>());
        expect(harness.server.mountedServices, equals(<SystemService>[echo]));
        expect(harness.server.findService<EchoTestSystemService>(), same(echo));
        expect(
          harness.server.findService<kanban.KanbanSystemService>(),
          isNull,
          reason: 'explicit services:[...] must override enableKanban',
        );
        expect(echo.manifest.commands, hasLength(1));
        expect(
          echo.manifest.commands.single.directToolNameFor(
            EchoTestSystemService.kServiceId,
          ),
          equals('echo_test_echo'),
        );

        // The scoped command is exposed in Segment 0 as its canonical direct
        // tool name (`echo_test_echo`) and callable via legacyAlias or envelope.
        expect(harness.leadToolNames, contains('echo_test_echo'));
        final echoRes = await _invokeSyscall(
          harness,
          kSysServiceCallName,
          const <String, dynamic>{
            'service': EchoTestSystemService.kServiceId,
            'command': 'echo',
            'args': <String, dynamic>{'message': 'hello echo'},
          },
        );
        expect(echoRes.ok, isTrue, reason: '${echoRes.error}');
        expect(
          echoRes.value,
          equals(<String, dynamic>{
            'echo': 'hello echo',
            'serviceId': EchoTestSystemService.kServiceId,
          }),
        );

        // The extension RPC route registered in onMount answers on the wire.
        final rpcRes =
            await harness.client.sendRequest(
                  EchoTestSystemService.kRpcMethod,
                  const <String, dynamic>{'message': 'rpc hello'},
                )
                as Map<String, dynamic>;
        expect(
          rpcRes,
          equals(<String, dynamic>{
            'echo': 'rpc hello',
            'serviceId': EchoTestSystemService.kServiceId,
          }),
        );

        await harness.dispose();
        expect(echo.disposed, isTrue);
        expect(disposeLog, equals(<String>[EchoTestSystemService.kServiceId]));
      },
    );

    test('(d) AcpServer.dispose runs mounted services in reverse mount order', () async {
      final disposeLog = <String>[];
      final first = _RecordingSystemService('rec_first', disposeLog);
      final second = _RecordingSystemService('rec_second', disposeLog);
      final pair = InMemoryAcpStreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(services: <SystemService>[first, second]),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      expect(first.mounted, isTrue);
      expect(second.mounted, isTrue);
      expect(server.mountedServices, equals(<SystemService>[first, second]));

      await server.dispose();
      expect(disposeLog, equals(<String>['rec_second', 'rec_first']));
    });

    test(
      '(e) CLI /kanban and /stack fail closed when the daemon peer '
      'answers -32601 ([Kanban Error]/[Stack Error] + failed)',
      () async {
        final peer = _MethodNotFoundPeer();
        final state =
            CliSessionState(
                cliMode: ResolvedCliMode.bot,
                cwd: '/tmp/fm_no_kanban_cli',
                agentHomeDir: '/tmp/fm_no_kanban_cli',
              )
              ..sessionId = 'sess_cli_test';

        final kanbanOut = StringBuffer();
        final kanbanAction =
            await CliKanbanAndBoardCommands(
              out: kanbanOut,
              peer: peer,
              state: state,
            ).handleKanban('/kanban list');
        expect(kanbanAction.failed, isTrue);
        expect(kanbanOut.toString(), contains('[Kanban Error]'));
        expect(kanbanOut.toString(), contains('-32601'));
        expect(kanbanOut.toString(), contains('Method not found'));

        final stackOut = StringBuffer();
        final stackAction =
            await CliVcsAndGrowthCommands(
              out: stackOut,
              peer: peer,
              state: state,
            ).handleStack('/stack list');
        expect(stackAction.failed, isTrue);
        expect(stackOut.toString(), contains('[Stack Error]'));
        expect(stackOut.toString(), contains('-32601'));
        expect(stackOut.toString(), contains('Method not found'));

        expect(
          peer.requestedMethods,
          equals(<String>[
            kanban.KanbanRpcMethods.boardList,
            kanban.KanbanRpcMethods.stackList,
          ]),
        );
      },
    );
  });
}
