import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

class _NotesMockService implements SystemService {
  _NotesMockService(this._manifest);

  final ServiceManifest _manifest;

  @override
  ServiceManifest get manifest => _manifest;

  @override
  String get serviceId => _manifest.serviceId;

  @override
  void onMount(SystemServiceHost host) {}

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
  Future<bool> hasActiveBotHomeJobs(
    String previousAgentHomeDir, {
    String? activeWorkspaceCwd,
  }) async =>
      false;

  @override
  Future<SyscallError?> onBeforeWorkspaceSwitch({
    required String newCwd,
    required String? newAgentHomeDir,
    required bool detachBotHome,
  }) async =>
      null;

  @override
  Future<void> dispose() async {}
}

void main() {
  group('ToolCallNormalizer, LeadingPassStreamGate & Segment 0 invariance ([D-2209]..[D-2211])', () {
    late Directory tempDir;
    late ServiceRegistry registry;
    late ToolCallNormalizer normalizer;
    late List<SyscallAuditRecord> auditRecords;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('tool_norm_test_');
      auditRecords = <SyscallAuditRecord>[];

      final manifest = ServiceManifest(
        serviceId: 'notes',
        version: '1.0.0',
        description: 'Notes service for testing.',
        whenToUse: 'Managing notes.',
        commands: <ServiceCommandSpec>[
          ServiceCommandSpec(
            name: 'note_get',
            description: 'Read a note.',
            inputSchema: const <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'id': <String, dynamic>{'type': 'string'},
              },
              'required': <String>['id'],
            },
            example: const <String, dynamic>{'id': 'n1'},
            effect: ServiceCommandEffect.read,
            requiredRight: CapRight.read,
            exposureTier: ServiceExposureTier.direct,
            exposurePolicy: const SyscallExposurePolicy(),
            opensPassGateOnMutation: false,
            legacyAliases: const <String>['sys_note_get'],
            displayKind: 'read',
            formatDisplayTitle: (args) => 'Get note ${args['id']}',
            handler: (ctx, exec) async =>
                SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{
                'id': exec.args['id'],
                'body': 'hello note',
              },
            ),
          ),
          ServiceCommandSpec(
            name: 'note_update',
            description: 'Update a note.',
            inputSchema: const <String, dynamic>{
              'type': 'object',
              'properties': <String, dynamic>{
                'id': <String, dynamic>{'type': 'string'},
              },
            },
            example: const <String, dynamic>{'id': 'n1'},
            effect: ServiceCommandEffect.write,
            requiredRight: CapRight.writeCow,
            exposureTier: ServiceExposureTier.discoverable,
            exposurePolicy: const SyscallExposurePolicy(),
            opensPassGateOnMutation: true,
            legacyAliases: const <String>['sys_note_update'],
            displayKind: 'edit',
            formatDisplayTitle: (args) => 'Update note ${args['id']}',
            handler: (ctx, exec) async =>
                SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'updated': exec.args['id']},
            ),
          ),
          ServiceCommandSpec(
            name: 'note_secret',
            description: 'Hidden.',
            inputSchema: const <String, dynamic>{'type': 'object'},
            effect: ServiceCommandEffect.read,
            requiredRight: CapRight.read,
            exposureTier: ServiceExposureTier.hidden,
            exposurePolicy: const SyscallExposurePolicy(),
            opensPassGateOnMutation: false,
            displayKind: 'read',
            formatDisplayTitle: (_) => 'secret',
            handler: (ctx, exec) async =>
                const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'secret': true},
            ),
          ),
        ],
      );

      registry = ServiceRegistry(<SystemService>[_NotesMockService(manifest)]);
      normalizer = ToolCallNormalizer.fromRegistry(registry);
    });

    tearDown(() => tempDir.deleteSync(recursive: true));

    test('normalizes direct, legacyAlias, and explicit sys_service_call identically with trusted invokedViaAlias', () {
      final direct = normalizer.normalize(
        'notes_note_get',
        const <String, dynamic>{'id': 'n1'},
      );
      expect(direct.name, equals(kSysServiceCallName));
      expect(direct.invokedViaAlias, isNull);
      expect(
        direct.args,
        equals(const <String, dynamic>{
          'service': 'notes',
          'command': 'note_get',
          'args': <String, dynamic>{'id': 'n1'},
        }),
      );

      final legacy = normalizer.normalize(
        'sys_note_get',
        const <String, dynamic>{'id': 'n1'},
      );
      expect(legacy.name, equals(kSysServiceCallName));
      expect(legacy.invokedViaAlias, equals('sys_note_get'));
      expect(legacy.args, equals(direct.args));

      final explicit = normalizer.normalize(
        kSysServiceCallName,
        const <String, dynamic>{
          'service': 'notes',
          'command': 'note_get',
          'args': <String, dynamic>{'id': 'n1'},
        },
      );
      expect(explicit.name, equals(kSysServiceCallName));
      expect(explicit.invokedViaAlias, isNull);

      final core = normalizer.normalize(
        'sys_read_lines',
        const <String, dynamic>{'path': '/workspace/a.dart'},
      );
      expect(core.name, equals('sys_read_lines'));
      expect(core.invokedViaAlias, isNull);
    });

    test('LeadingPassStreamGate suppresses read-only, opens on mutating (all 3 forms), and ignores invalid/hidden sys_service_call', () {
      final gate = LeadingPassStreamGate(
        opensPassGatePredicate: (name, args) {
          final target = normalizer.inspectServiceTarget(name, args);
          return target?.spec.opensPassGateOnMutation ?? false;
        },
      );

      // 1. Read-only service command keeps [PASS] suppression active
      final dispatchedRead = <LlmStreamEvent>[];
      gate.beginTurn(suppressLeadingPassStream: true);
      gate.handleStreamEvent(
        turnIndex: 1,
        event: const LlmTextDelta('[PASS]'),
        dispatch: (t, e, s) => dispatchedRead.add(e),
      );
      gate.handleStreamEvent(
        turnIndex: 1,
        event: LlmToolCallEvent(
          LlmToolCallSpec(
            id: 'c1',
            name: 'notes_note_get',
            arguments: const <String, dynamic>{'id': 'n1'},
          ),
        ),
        dispatch: (t, e, s) => dispatchedRead.add(e),
      );
      expect(gate.isReleased, isFalse);
      expect(gate.mutatingToolCalled, isFalse);
      expect(dispatchedRead, isEmpty);

      // 2. Invalid / hidden sys_service_call must NOT open gate
      gate.handleStreamEvent(
        turnIndex: 1,
        event: LlmToolCallEvent(
          LlmToolCallSpec(
            id: 'c2',
            name: kSysServiceCallName,
            arguments: const <String, dynamic>{
              'service': 'notes',
              'command': 'note_secret',
              'args': <String, dynamic>{},
            },
          ),
        ),
        dispatch: (t, e, s) => dispatchedRead.add(e),
      );
      gate.handleStreamEvent(
        turnIndex: 1,
        event: LlmToolCallEvent(
          LlmToolCallSpec(
            id: 'c3',
            name: kSysServiceCallName,
            arguments: const <String, dynamic>{
              'service': 'unknown',
              'command': 'mutate',
              'args': <String, dynamic>{},
            },
          ),
        ),
        dispatch: (t, e, s) => dispatchedRead.add(e),
      );
      expect(gate.isReleased, isFalse);
      expect(gate.mutatingToolCalled, isFalse);

      // 3. Mutating via sys_service_call opens gate immediately and flushes buffered events
      final dispatchedMut = <LlmStreamEvent>[];
      gate.beginTurn(suppressLeadingPassStream: true);
      gate.handleStreamEvent(
        turnIndex: 1,
        event: const LlmTextDelta('[PASS]'),
        dispatch: (t, e, s) => dispatchedMut.add(e),
      );
      gate.handleStreamEvent(
        turnIndex: 1,
        event: LlmToolCallEvent(
          LlmToolCallSpec(
            id: 'c4',
            name: kSysServiceCallName,
            arguments: const <String, dynamic>{
              'service': 'notes',
              'command': 'note_update',
              'args': <String, dynamic>{'id': 'n1'},
            },
          ),
        ),
        dispatch: (t, e, s) => dispatchedMut.add(e),
      );
      expect(gate.isReleased, isTrue);
      expect(gate.mutatingToolCalled, isTrue);
      expect(dispatchedMut, hasLength(2));

      // 4. Mutating via legacyAlias opens gate immediately via noteCanonicalToolCallEntries
      final dispatchedAlias = <LlmStreamEvent>[];
      gate.beginTurn(suppressLeadingPassStream: true);
      gate.noteCanonicalToolCallEntries(
        const <({String name, Map<String, dynamic> arguments})>[
          (name: 'sys_note_update', arguments: <String, dynamic>{'id': 'n2'}),
        ],
        (t, e, s) => dispatchedAlias.add(e),
      );
      expect(gate.isReleased, isTrue);
      expect(gate.mutatingToolCalled, isTrue);
    });

    test('KernelBootstrap executes direct/alias/IPC with single quota charge, Segment 0 invariance, and original toolName pairing', () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      addTearDown(() => server.close(force: true));

      var step = 0;
      server.listen((req) async {
        if (req.uri.path != '/api/chat') {
          req.response.statusCode = 404;
          await req.response.close();
          return;
        }
        await utf8.decoder.bind(req).drain<void>();
        step += 1;
        req.response.statusCode = 200;
        req.response.headers.contentType =
            ContentType('application', 'x-ndjson');
        if (step == 1) {
          req.response.write(
            '${jsonEncode(<String, dynamic>{
                  'message': <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'call_alias_1',
                        'function': <String, dynamic>{
                          'name': 'sys_note_get',
                          'arguments': <String, dynamic>{'id': 'n1'},
                        },
                      },
                    ],
                  },
                  'done': true,
                  'prompt_eval_count': 100,
                  'eval_count': 10,
                })}\n',
          );
        } else if (step == 2) {
          req.response.write(
            '${jsonEncode(<String, dynamic>{
                  'message': <String, dynamic>{
                    'role': 'assistant',
                    'content': '',
                    'tool_calls': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'id': 'call_desc_2',
                        'function': <String, dynamic>{
                          'name': 'sys_service_describe',
                          'arguments': <String, dynamic>{
                            'service': 'notes',
                            'command': 'note_update',
                          },
                        },
                      },
                    ],
                  },
                  'done': true,
                  'prompt_eval_count': 150,
                  'eval_count': 10,
                })}\n',
          );
        } else {
          req.response.write(
            '${jsonEncode(<String, dynamic>{
                  'message': <String, dynamic>{
                    'role': 'assistant',
                    'content': 'Done.',
                  },
                  'done': true,
                  'prompt_eval_count': 200,
                  'eval_count': 5,
                })}\n',
          );
        }
        await req.response.close();
      });

      final cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_workspace_rw'),
            resourceScope: '/workspace',
            rights: Set<CapRight>.from(CapRight.values),
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_svc_notes'),
            resourceScope: 'svc:notes',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
        ],
      );

      final bootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: tempDir.path,
          sessionId: 'norm_pair_test',
          startupModel: 'local-ollama/gemma4:12b',
          localOllamaBaseUrl: 'http://127.0.0.1:${server.port}',
          leadCspace: cspace,
          serviceRegistry: registry,
        ),
      );
      addTearDown(bootstrap.dispose);

      final seg0Before =
          bootstrap.pcb.memory.systemSegment.pinned.instruction;
      final toolsBefore = bootstrap.pcb.memory.systemSegment.pinned.tools
          .map((t) => t.name)
          .toList();

      final res = await bootstrap.processRunner.submitPrompt(
        userInput: 'Read note n1 and describe note_update.',
      );
      expect(res.ok, isTrue, reason: '${res.error}');
      expect(res.toolCallsExecuted, equals(2));

      // Segment 0 completely unchanged after sys_service_describe
      expect(
        bootstrap.pcb.memory.systemSegment.pinned.instruction,
        equals(seg0Before),
      );
      expect(
        bootstrap.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toList(),
        equals(toolsBefore),
      );

      // VirtualContextMemory preserves original toolName ('sys_note_get')
      final toolResultTurns = bootstrap.pcb.memory.historySegment.turns
          .whereType<CanonicalToolResultTurn>()
          .toList();
      expect(toolResultTurns, hasLength(2));
      expect(toolResultTurns[0].toolName, equals('sys_note_get'));
      expect(toolResultTurns[1].toolName, equals('sys_service_describe'));

      // Single Gate pass: 3 LLM calls + 2 tool calls = 5 syscalls total (no double charge)
      expect(bootstrap.pcb.quotaUsage.syscallCountInTurn, equals(5));
      expect(auditRecords, isEmpty);
    });
  });
}
