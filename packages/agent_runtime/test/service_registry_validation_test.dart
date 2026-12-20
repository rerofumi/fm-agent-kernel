import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

class _TestManifestService implements SystemService {
  _TestManifestService(
    this._manifest, {
    this.lifecyclePolicy,
    this.onDispose,
  });

  final ServiceManifest _manifest;
  final SessionLifecyclePolicy? lifecyclePolicy;
  final Future<void> Function()? onDispose;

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
      lifecyclePolicy;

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
  Future<void> dispose() async {
    await onDispose?.call();
  }
}

ServiceCommandSpec _cmd({
  required String name,
  ServiceExposureTier tier = ServiceExposureTier.direct,
  ServiceCommandEffect effect = ServiceCommandEffect.read,
  CapRight right = CapRight.read,
  bool opensPassGate = false,
  String description = 'Test command.',
  Map<String, dynamic>? inputSchema = const <String, dynamic>{
    'type': 'object',
    'properties': <String, dynamic>{},
  },
  Map<String, dynamic>? example = const <String, dynamic>{},
  List<String> legacyAliases = const <String>[],
}) {
  return ServiceCommandSpec(
    name: name,
    description: description,
    inputSchema: inputSchema ?? const <String, dynamic>{},
    example: example,
    effect: effect,
    requiredRight: right,
    exposureTier: tier,
    exposurePolicy: const SyscallExposurePolicy(),
    opensPassGateOnMutation: opensPassGate,
    legacyAliases: legacyAliases,
    displayKind: effect == ServiceCommandEffect.read ? 'read' : 'edit',
    formatDisplayTitle: (args) => '$name($args)',
    handler: (ctx, exec) async => SyscallResult<Map<String, dynamic>>.success(
      <String, dynamic>{'cmd': name, 'args': exec.args},
    ),
  );
}

ServiceManifest _manifest({
  required String id,
  String version = '1.0.0',
  String description = 'Test service',
  String whenToUse = 'When testing.',
  List<ServiceCommandSpec> commands = const <ServiceCommandSpec>[],
  Set<String> rpcMethods = const <String>{},
  Set<String> rpcNotifications = const <String>{},
  Set<String> ownedSessionKeyPrefixes = const <String>{},
  Set<String> ownedWorkspacePrefixes = const <String>{},
  List<String> botHomeReadOnlySubpaths = const <String>[],
  List<String> botHomeWritableExceptions = const <String>[],
  bool usesServiceMaxSteps = false,
}) {
  return ServiceManifest(
    serviceId: id,
    version: version,
    description: description,
    whenToUse: whenToUse,
    commands: commands,
    rpcMethods: rpcMethods,
    rpcNotifications: rpcNotifications,
    ownedSessionKeyPrefixes: ownedSessionKeyPrefixes,
    ownedWorkspacePrefixes: ownedWorkspacePrefixes,
    botHomeReadOnlySubpaths: botHomeReadOnlySubpaths,
    botHomeWritableExceptions: botHomeWritableExceptions,
    usesServiceMaxStepsForOwnedWorkspaces: usesServiceMaxSteps,
  );
}

void main() {
  group('ServiceRegistry validation & lifecycle ([D-2207], [D-2208])', () {
    test('registers 0, 1, and multiple services including same command names across different services', () {
      final empty = ServiceRegistry(const <SystemService>[]);
      expect(empty.isEmpty, isTrue);

      final svcA = _TestManifestService(
        _manifest(
          id: 'alpha',
          commands: <ServiceCommandSpec>[
            _cmd(name: 'board_get'),
            _cmd(name: 'board_reorder', tier: ServiceExposureTier.discoverable, effect: ServiceCommandEffect.write, right: CapRight.writeCow, opensPassGate: true),
          ],
        ),
      );
      final svcB = _TestManifestService(
        _manifest(
          id: 'beta',
          commands: <ServiceCommandSpec>[
            _cmd(name: 'board_get'),
            _cmd(name: 'internal_op', tier: ServiceExposureTier.hidden, example: null),
          ],
        ),
      );

      final registry = ServiceRegistry(<SystemService>[svcB, svcA]);
      expect(
        registry.sortedServices.map((s) => s.serviceId).toList(),
        equals(const <String>['alpha', 'beta']),
      );
      expect(registry.lookupByDirectToolName('alpha_board_get'), isNotNull);
      expect(registry.lookupByDirectToolName('beta_board_get'), isNotNull);
      expect(registry.lookupByDirectToolName('alpha_board_reorder'), isNull);
      expect(registry.lookupCommand('beta', 'internal_op'), isNotNull);

      // JSON round-trip of manifest schema
      final jsonMap = svcA.manifest.toManifestSchemaJson();
      final roundTrip = jsonDecode(jsonEncode(jsonMap)) as Map<String, dynamic>;
      expect(roundTrip['serviceId'], equals('alpha'));
      expect((roundTrip['commands'] as List<dynamic>), hasLength(2));
    });

    test('fails fast on all 7 ServiceManifest validation rules (§3.2)', () {
      // 1. Invalid serviceId & reserved 'sys' & empty metadata
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(_manifest(id: 'Bad-Id')),
        ]),
        throwsArgumentError,
      );
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(_manifest(id: 'sys')),
        ]),
        throwsArgumentError,
      );
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(_manifest(id: 'valid_svc', description: '   ')),
        ]),
        throwsArgumentError,
      );

      // 2. effect == read with opensPassGateOnMutation == true or writeCow/vcsTx
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(
              id: 'reader',
              commands: <ServiceCommandSpec>[
                _cmd(name: 'peek', effect: ServiceCommandEffect.read, opensPassGate: true),
              ],
            ),
          ),
        ]),
        throwsArgumentError,
      );
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(
              id: 'reader',
              commands: <ServiceCommandSpec>[
                _cmd(name: 'peek', effect: ServiceCommandEffect.read, right: CapRight.writeCow),
              ],
            ),
          ),
        ]),
        throwsArgumentError,
      );

      // 3. Duplicate serviceId / duplicate command name
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(_manifest(id: 'dup_svc')),
          _TestManifestService(_manifest(id: 'dup_svc')),
        ]),
        throwsA(isA<ServiceRegistrationError>().having(
          (e) => e.reason,
          'reason',
          'DUPLICATE_SERVICE_OR_COMMAND',
        )),
      );
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(
              id: 'dup_cmd',
              commands: <ServiceCommandSpec>[_cmd(name: 'run'), _cmd(name: 'run')],
            ),
          ),
        ]),
        throwsA(isA<ServiceRegistrationError>().having(
          (e) => e.reason,
          'reason',
          'DUPLICATE_SERVICE_OR_COMMAND',
        )),
      );

      // 4. Missing schema/example for non-hidden & legacyAliases on hidden
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(
              id: 'bad_schema',
              commands: <ServiceCommandSpec>[
                _cmd(name: 'oops', example: null),
              ],
            ),
          ),
        ]),
        throwsArgumentError,
      );
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(
              id: 'bad_hidden',
              commands: <ServiceCommandSpec>[
                _cmd(
                  name: 'secret',
                  tier: ServiceExposureTier.hidden,
                  legacyAliases: const <String>['sys_secret'],
                  example: null,
                ),
              ],
            ),
          ),
        ]),
        throwsArgumentError,
      );

      // 5. Tool name / legacyAlias / core 48 collision
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(
              id: 'collide',
              commands: <ServiceCommandSpec>[
                _cmd(
                  name: 'read',
                  legacyAliases: const <String>['sys_read_lines'],
                ),
              ],
            ),
          ),
        ]),
        throwsA(isA<ServiceRegistrationError>().having(
          (e) => e.reason,
          'reason',
          'TOOL_NAME_COLLISION',
        )),
      );

      // 6. RPC method collision
      expect(
        () => ServiceRegistry(
          <SystemService>[
            _TestManifestService(
              _manifest(id: 'rpc_a', rpcMethods: const <String>{'_fm_agent_os/x'}),
            ),
            _TestManifestService(
              _manifest(id: 'rpc_b', rpcMethods: const <String>{'_fm_agent_os/x'}),
            ),
          ],
        ),
        throwsA(isA<ServiceRegistrationError>().having(
          (e) => e.reason,
          'reason',
          'RPC_METHOD_COLLISION',
        )),
      );

      // 7. Owned prefix overlap (core reserved & cross-service)
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(id: 'pfx_core', ownedSessionKeyPrefixes: const <String>{'chat:sub'}),
          ),
        ]),
        throwsA(isA<ServiceRegistrationError>().having(
          (e) => e.reason,
          'reason',
          'OWNED_PREFIX_COLLISION',
        )),
      );
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(id: 'pfx_a', ownedWorkspacePrefixes: const <String>{'ws-card-'}),
          ),
          _TestManifestService(
            _manifest(id: 'pfx_b', ownedWorkspacePrefixes: const <String>{'ws-card-special-'}),
          ),
        ]),
        throwsA(isA<ServiceRegistrationError>().having(
          (e) => e.reason,
          'reason',
          'OWNED_PREFIX_COLLISION',
        )),
      );
    });

    test('produces byte-identical Segment 0 regardless of mount order', () {
      final tempDir = Directory.systemTemp.createTempSync('svc_reg_seg0_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final svcA = _TestManifestService(
        _manifest(
          id: 'alpha',
          description: 'Alpha service.',
          whenToUse: 'Use alpha.',
          botHomeReadOnlySubpaths: const <String>['alpha_data'],
          commands: <ServiceCommandSpec>[
            _cmd(name: 'get'),
            _cmd(name: 'hidden_op', tier: ServiceExposureTier.hidden, example: null),
          ],
        ),
      );
      final svcB = _TestManifestService(
        _manifest(
          id: 'beta',
          description: 'Beta service.',
          whenToUse: 'Use beta.',
          botHomeReadOnlySubpaths: const <String>['beta_data'],
          commands: <ServiceCommandSpec>[
            _cmd(name: 'list'),
            _cmd(name: 'reorder', tier: ServiceExposureTier.discoverable, effect: ServiceCommandEffect.write, right: CapRight.writeCow, opensPassGate: true),
          ],
        ),
      );

      final cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_ws'),
            resourceScope: '/workspace',
            rights: Set<CapRight>.from(CapRight.values),
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_a'),
            resourceScope: 'svc:alpha',
            rights: const <CapRight>{CapRight.read},
          ),
          CapabilityEntry(
            handle: const CapHandle('cap_b'),
            resourceScope: 'svc:beta',
            rights: const <CapRight>{CapRight.read, CapRight.writeCow},
          ),
        ],
      );
      final roots = ExecutionRoots(
        targetWorkspaceDir: tempDir.path,
        isTargetDerivedFromAgentHome: false,
      );
      const compiler = SessionContextCompiler();

      final compiledAB = compiler
          .compile(
            roots: roots,
            stage: 1,
            execPolicy: ExecPolicyConfig(),
            leadCspace: cspace,
            serviceRegistry: ServiceRegistry(<SystemService>[svcA, svcB]),
          )
          .value!;
      final compiledBA = compiler
          .compile(
            roots: roots,
            stage: 1,
            execPolicy: ExecPolicyConfig(),
            leadCspace: cspace,
            serviceRegistry: ServiceRegistry(<SystemService>[svcB, svcA]),
          )
          .value!;

      expect(
        compiledAB.contextSnapshot.compiledInstruction,
        equals(compiledBA.contextSnapshot.compiledInstruction),
      );
      expect(
        compiledAB.leadToolSchemas.map((s) => s.name).toList(),
        equals(compiledBA.leadToolSchemas.map((s) => s.name).toList()),
      );
      expect(
        compiledAB.contextSnapshot.compiledInstruction,
        contains('[Available System Services]'),
      );
      // Hidden command name must never leak
      expect(
        compiledAB.contextSnapshot.compiledInstruction,
        isNot(contains('hidden_op')),
      );
      // Direct tools are sorted lexicographically and discoverable is omitted
      final toolNames = compiledAB.leadToolSchemas.map((s) => s.name).toList();
      final sorted = List<String>.from(toolNames)..sort();
      expect(toolNames, equals(sorted));
      expect(toolNames, containsAll(const <String>['alpha_get', 'beta_list']));
      expect(toolNames, isNot(contains('beta_reorder')));
    });

    test('disposeAll runs in strict reverse mount order and isolates errors', () async {
      final order = <String>[];
      final s1 = _TestManifestService(
        _manifest(id: 'svc_one'),
        onDispose: () async => order.add('svc_one'),
      );
      final s2 = _TestManifestService(
        _manifest(id: 'svc_two'),
        onDispose: () async {
          order.add('svc_two');
          throw StateError('boom in svc_two');
        },
      );
      final s3 = _TestManifestService(
        _manifest(id: 'svc_three'),
        onDispose: () async => order.add('svc_three'),
      );

      final registry = ServiceRegistry(<SystemService>[s1, s2, s3]);
      await expectLater(registry.disposeAll(), throwsStateError);
      expect(order, equals(const <String>['svc_three', 'svc_two', 'svc_one']));
    });

    test('resolveSessionPolicy fails closed on conflict across services', () {
      final policy = SessionLifecyclePolicy(
        executionCategory: SessionExecutionCategory.autonomousTask,
      );
      final s1 = _TestManifestService(_manifest(id: 'svc_a'), lifecyclePolicy: policy);
      final s2 = _TestManifestService(_manifest(id: 'svc_b'), lifecyclePolicy: policy);
      final registry = ServiceRegistry(<SystemService>[s1, s2]);

      expect(
        () => registry.resolveSessionPolicy(
          SessionKey(
            personaId: 'coder',
            contextId: 'card:123',
          ),
          const ExecutionRoots(
            targetWorkspaceDir: '/tmp/ws',
            isTargetDerivedFromAgentHome: false,
          ),
        ),
        throwsA(isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('SESSION_POLICY_CONFLICT'),
        )),
      );
    });

    test('deriveChildSession isolates serviceRegistry and appliedServiceIds for personaConsult and retrospective', () {
      final registry = ServiceRegistry(<SystemService>[
        _TestManifestService(_manifest(id: 'svc_iso')),
      ]);
      final parent = KernelBootstrapConfig(
        workspaceHostRoot: '/tmp/ws',
        serviceRegistry: registry,
        appliedServiceIds: const <String>{'svc_iso'},
      );

      final consult = parent.deriveChildSession(
        kind: DerivedSessionKind.personaConsult,
      );
      expect(consult.serviceRegistry, isNull);
      expect(consult.appliedServiceIds, isEmpty);

      final retro = parent.deriveChildSession(
        kind: DerivedSessionKind.retrospective,
      );
      expect(retro.serviceRegistry, isNull);
      expect(retro.appliedServiceIds, isEmpty);

      final autonomous = parent.deriveChildSession(
        kind: DerivedSessionKind.autonomousTaskExecution,
      );
      expect(autonomous.serviceRegistry, same(registry));
      expect(autonomous.appliedServiceIds, equals(const <String>{'svc_iso'}));
    });
  });
}
