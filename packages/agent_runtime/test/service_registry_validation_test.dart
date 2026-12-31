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

      // 7. Owned prefix overlap (core reserved & cross-service; [D-2702])
      for (final collidingPrefix in const <String>[
        'chat:direct:sub',
        'chat:',
        'chat:main',
        'consult:sub',
        'default',
      ]) {
        expect(
          () => ServiceRegistry(<SystemService>[
            _TestManifestService(
              _manifest(
                id: 'pfx_core',
                ownedSessionKeyPrefixes: <String>{collidingPrefix},
              ),
            ),
          ]),
          throwsA(isA<ServiceRegistrationError>().having(
            (e) => e.reason,
            'reason',
            'OWNED_PREFIX_COLLISION',
          )),
          reason: 'Prefix "$collidingPrefix" must collide with core reserved prefixes',
        );
      }
      // Ring 1 conference service may own 'chat:group' and 'conference:' without colliding with core 1:1 prefixes.
      expect(
        () => ServiceRegistry(<SystemService>[
          _TestManifestService(
            _manifest(
              id: 'conference',
              ownedSessionKeyPrefixes: const <String>{
                'chat:group',
                'conference:',
              },
            ),
          ),
        ]),
        returnsNormally,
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

    test('buildMountedServicesReport computes Segment 0 estimated tokens accurately ([D-2310])', () {
      const estimator = TokenEstimator();
      final svcMixed = _TestManifestService(
        _manifest(
          id: 'mixed_svc',
          description: 'Mixed service.',
          whenToUse: 'When mixing.',
          commands: <ServiceCommandSpec>[
            _cmd(name: 'read_item', description: 'Reads an item.'),
            _cmd(
              name: 'reorder',
              tier: ServiceExposureTier.discoverable,
              effect: ServiceCommandEffect.write,
              right: CapRight.writeCow,
              opensPassGate: true,
            ),
            _cmd(
              name: 'secret_op',
              tier: ServiceExposureTier.hidden,
              example: null,
            ),
          ],
        ),
      );
      final svcDirectOnly = _TestManifestService(
        _manifest(
          id: 'direct_only',
          description: 'Direct only service.',
          whenToUse: 'When direct.',
          commands: <ServiceCommandSpec>[
            _cmd(name: 'ping', description: 'Pings.'),
          ],
        ),
      );
      final svcHiddenOnly = _TestManifestService(
        _manifest(
          id: 'hidden_only',
          description: 'Hidden only service.',
          whenToUse: 'Never directly.',
          commands: <ServiceCommandSpec>[
            _cmd(
              name: 'internal',
              tier: ServiceExposureTier.hidden,
              example: null,
            ),
          ],
        ),
      );
      final svcUnexposedDirect = _TestManifestService(
        _manifest(
          id: 'unexposed_svc',
          description: 'Unexposed service.',
          whenToUse: 'In another mode.',
          commands: <ServiceCommandSpec>[
            _cmd(name: 'write', description: 'Writes data.'),
          ],
        ),
      );

      final mixedTool = SyscallToolSchema(
        name: 'mixed_svc_read_item',
        description: 'Reads an item.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
        },
      );
      final directOnlyTool = SyscallToolSchema(
        name: 'direct_only_ping',
        description: 'Pings.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
        },
      );
      final unrelatedTool = SyscallToolSchema(
        name: 'core_unrelated',
        description: 'Core tool.',
        parametersJsonSchema: const <String, dynamic>{
          'type': 'object',
          'properties': <String, dynamic>{},
        },
      );

      final registry = ServiceRegistry(<SystemService>[
        svcMixed,
        svcDirectOnly,
        svcHiddenOnly,
        svcUnexposedDirect,
      ]);
      final report = registry.buildMountedServicesReport(
        leadToolSchemas: <SyscallToolSchema>[
          mixedTool,
          directOnlyTool,
          unrelatedTool,
        ],
        tokenEstimator: estimator,
      );

      final byId = <String, Map<String, dynamic>>{
        for (final entry in report) entry['id'] as String: entry,
      };

      final expectedMixedToolTokens =
          estimator.estimateTextTokens(jsonEncode(mixedTool.toJson())) +
          TokenEstimator.toolSchemaOverheadTokens;
      final expectedMixedIndexTokens = estimator.estimateTextTokens(
        '- mixed_svc: Mixed service. When to use: When mixing.',
      );
      final mixed = byId['mixed_svc']!;
      expect(mixed['version'], equals('1.0.0'));
      expect(mixed['directTools'], equals(const <String>['mixed_svc_read_item']));
      expect(mixed['discoverableCommands'], equals(const <String>['reorder']));
      expect(mixed['estimatedToolSchemaTokens'], equals(expectedMixedToolTokens));
      expect(mixed['estimatedServiceIndexTokens'], equals(expectedMixedIndexTokens));
      expect(
        mixed['estimatedSegment0Tokens'],
        equals(expectedMixedToolTokens + expectedMixedIndexTokens),
      );

      final expectedDirectOnlyTokens =
          estimator.estimateTextTokens(jsonEncode(directOnlyTool.toJson())) +
          TokenEstimator.toolSchemaOverheadTokens;
      final directOnly = byId['direct_only']!;
      expect(directOnly['estimatedToolSchemaTokens'], equals(expectedDirectOnlyTokens));
      expect(directOnly['estimatedServiceIndexTokens'], equals(0));
      expect(directOnly['estimatedSegment0Tokens'], equals(expectedDirectOnlyTokens));

      final hiddenOnly = byId['hidden_only']!;
      expect(hiddenOnly['estimatedToolSchemaTokens'], equals(0));
      expect(hiddenOnly['estimatedServiceIndexTokens'], equals(0));
      expect(hiddenOnly['estimatedSegment0Tokens'], equals(0));

      final unexposed = byId['unexposed_svc']!;
      expect(unexposed['estimatedToolSchemaTokens'], equals(0));
      expect(unexposed['estimatedServiceIndexTokens'], equals(0));
      expect(unexposed['estimatedSegment0Tokens'], equals(0));
    });

    test('ContextInspectionService.inspect populates per-service estimated tokens ([D-2311])', () {
      final tmp = Directory.systemTemp.createTempSync('ctx_inspect_svc_tok_');
      addTearDown(() => tmp.deleteSync(recursive: true));
      Directory('${tmp.path}/.jj/repo/store').createSync(recursive: true);

      final svc = _TestManifestService(
        _manifest(
          id: 'note_svc',
          description: 'Note service.',
          whenToUse: 'Taking notes.',
          commands: <ServiceCommandSpec>[
            _cmd(name: 'read', description: 'Reads a note.'),
            _cmd(
              name: 'compact',
              tier: ServiceExposureTier.discoverable,
              effect: ServiceCommandEffect.write,
              right: CapRight.writeCow,
              opensPassGate: true,
            ),
          ],
        ),
      );

      const inspector = ContextInspectionService();
      final res = inspector.inspect(
        ContextInspectionRequest(
          cwd: tmp.path,
          stage: 3,
          leadCspace: CapabilityTable(
            initialEntries: <CapabilityEntry>[
              CapabilityEntry(
                handle: const CapHandle('cap_svc_note'),
                resourceScope: 'svc:note_svc',
                rights: const <CapRight>{CapRight.read, CapRight.writeCow},
              ),
            ],
          ),
          services: <SystemService>[svc],
        ),
      );
      expect(res.ok, isTrue, reason: res.error?.message);
      final report = res.value!;
      expect(report.mountedServices, hasLength(1));
      final entry = report.mountedServices.single;
      expect(entry['id'], equals('note_svc'));
      expect(entry['estimatedToolSchemaTokens'] as int, greaterThan(0));
      expect(entry['estimatedServiceIndexTokens'] as int, greaterThan(0));
      expect(
        entry['estimatedSegment0Tokens'],
        equals(
          (entry['estimatedToolSchemaTokens'] as int) +
              (entry['estimatedServiceIndexTokens'] as int),
        ),
      );
    });

    test('ServiceHostContext supports minimal narrow-facade mocks ([D-2307])', () async {
      final minimalHost = _MinimalCoreWorkspaceHost();
      final ctx = ServiceHostContext(
        core: minimalHost,
        workspace: minimalHost,
      );
      expect(ctx.core, same(minimalHost));
      expect(ctx.workspace, same(minimalHost));
      expect(ctx.runtime, isNull);
      expect(ctx.extensions, isNull);
      ctx.core.sendNotification('test/event', const <String, dynamic>{'ok': true});
      expect(minimalHost.sentNotifications, hasLength(1));
      expect(await ctx.workspace!.resolveOptionalAgentHomeDir(const <String, dynamic>{}), isNull);
    });

    test('ServiceHostContext.fromHost exposes all 4 narrow facades from SystemServiceHost ([D-2307], [D-3012])', () {
      final fullHost = _FullStubSystemServiceHost();
      final ctx = ServiceHostContext.fromHost(fullHost);
      expect(ctx.core, same(fullHost));
      expect(ctx.workspace, same(fullHost));
      expect(ctx.runtime, same(fullHost));
      expect(ctx.extensions, same(fullHost));
      expect(ctx.runtime!.decisionEvaluationPort, isNull);
      final fakePort = _FakeDecisionPort();
      ctx.runtime!.setDecisionEvaluationPort(fakePort);
      expect(ctx.runtime!.decisionEvaluationPort, same(fakePort));
      ctx.runtime!.setDecisionEvaluationPort(null);
      expect(ctx.runtime!.decisionEvaluationPort, isNull);

      final interceptor = _FakeApprovalInterceptor();
      ctx.extensions!.registerApprovalInterceptor(interceptor);
      expect(fullHost.registeredApprovalInterceptor, same(interceptor));
    });

    test('buildMountedServicesReport synchronizes estimatedServiceIndexTokens with CSpace and schemaContext visibility ([D-3011])', () {
      final svc = _TestManifestService(
        _manifest(
          id: 'eval_svc',
          description: 'Read-only evaluation service.',
          whenToUse: 'Evaluating candidates.',
          commands: <ServiceCommandSpec>[
            _cmd(
              name: 'score',
              tier: ServiceExposureTier.discoverable,
              effect: ServiceCommandEffect.read,
              right: CapRight.read,
            ),
          ],
        ),
      );
      final registry = ServiceRegistry(<SystemService>[svc]);
      final emptyCspace = CapabilityTable();
      final grantedCspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_svc_eval'),
            resourceScope: 'svc:eval_svc',
            rights: const <CapRight>{CapRight.read},
          ),
        ],
      );

      // Without cspace/schemaContext: backward-compatible static estimate > 0.
      final staticReport = registry.buildMountedServicesReport().single;
      expect(staticReport['estimatedServiceIndexTokens'] as int, greaterThan(0));

      // With cspace lacking 'svc:eval_svc': 0 index tokens and 0 Segment 0 tokens.
      final deniedReport = registry
          .buildMountedServicesReport(cspace: emptyCspace)
          .single;
      expect(deniedReport['estimatedToolSchemaTokens'], equals(0));
      expect(deniedReport['estimatedServiceIndexTokens'], equals(0));
      expect(deniedReport['estimatedSegment0Tokens'], equals(0));
      expect(deniedReport['grantedScopes'], isEmpty);

      // With cspace granting 'svc:eval_svc' in task phase: index tokens > 0.
      final taskSchemaCtx = SyscallSchemaBuildContext(
        roots: const ExecutionRoots(
          targetWorkspaceDir: '/tmp/ws',
          isTargetDerivedFromAgentHome: false,
        ),
        phase: SessionRunPhase.task,
        isStage2Multiprocess: true,
        isStage3Team: true,
        execPolicy: ExecPolicyConfig(),
        skillRegistry: SkillRegistry.empty(),
        enableStructuredStop: false,
      );
      final grantedReport = registry
          .buildMountedServicesReport(
            cspace: grantedCspace,
            schemaContext: taskSchemaCtx,
          )
          .single;
      expect(grantedReport['estimatedToolSchemaTokens'], equals(0));
      expect(grantedReport['estimatedServiceIndexTokens'] as int, greaterThan(0));
      expect(
        grantedReport['estimatedSegment0Tokens'],
        equals(grantedReport['estimatedServiceIndexTokens']),
      );

      // In retrospective phase, schemaContext hides all service commands -> 0 tokens.
      final retroSchemaCtx = SyscallSchemaBuildContext(
        roots: const ExecutionRoots(
          targetWorkspaceDir: '/tmp/ws',
          isTargetDerivedFromAgentHome: false,
        ),
        phase: SessionRunPhase.retrospective,
        isStage2Multiprocess: false,
        isStage3Team: false,
        execPolicy: ExecPolicyConfig(),
        skillRegistry: SkillRegistry.empty(),
        enableStructuredStop: false,
      );
      final retroReport = registry
          .buildMountedServicesReport(
            cspace: grantedCspace,
            schemaContext: retroSchemaCtx,
          )
          .single;
      expect(retroReport['estimatedServiceIndexTokens'], equals(0));
      expect(retroReport['estimatedSegment0Tokens'], equals(0));
    });
  });
}

class _MinimalCoreWorkspaceHost
    implements ServiceHostCore, ServiceHostWorkspace {
  final List<(String, Map<String, dynamic>)> sentNotifications =
      <(String, Map<String, dynamic>)>[];

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  bool get isDisposed => false;

  @override
  String? get activeWorkspaceCwd => '/tmp/ws';

  @override
  String? get activeAgentHomeDir => null;

  @override
  final SystemEventPort eventBus = SystemEventBus().scopeFor('test');

  @override
  void sendNotification(String method, Map<String, dynamic> params) {
    sentNotifications.add((method, params));
  }

  @override
  JjRepositoryLockRegistry get repoLockRegistry => JjRepositoryLockRegistry();

  @override
  String get jjExecutable => 'jj';

  @override
  Set<String> get knownAgentHomeDirs => const <String>{};

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async =>
      null;

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) => '/tmp/ws';
}

class _FakeDecisionPort implements RuntimeDecisionEvaluationPort {
  @override
  bool isAvailableForScope({required String cwd, String? agentHomeDir}) =>
      false;

  @override
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) async =>
      null;
}

class _FakeApprovalInterceptor implements ApprovalInterceptor {
  @override
  Future<ApprovalDecision?> tryAutoApprove(
    ApprovalRequest request, {
    required String cwd,
    String? agentHomeDir,
    CancellationToken? cancelToken,
  }) async =>
      null;
}

class _FullStubSystemServiceHost
    extends _MinimalCoreWorkspaceHost
    implements SystemServiceHost {
  @override
  final BackgroundJobPort backgroundJobs = BackgroundJobEngine().scopeFor('test');

  RuntimeDecisionEvaluationPort? _decisionEvaluationPort;
  ApprovalInterceptor? registeredApprovalInterceptor;

  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort =>
      _decisionEvaluationPort;

  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) {
    _decisionEvaluationPort = port;
  }

  @override
  void registerApprovalInterceptor(ApprovalInterceptor interceptor) {
    registeredApprovalInterceptor = interceptor;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
