import 'dart:convert';
import 'dart:io';

import 'package:agent_domain/agent_domain.dart'
    show ExecutionRoots, SessionKey, SessionRunPhase;
import 'package:agent_drivers/agent_drivers.dart'
    show JjRepositoryLockRegistry;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart'
    show
        KernelBootstrap,
        KernelBootstrapConfig,
        LeadingPassStreamGate,
        ServiceCommandBindingContext,
        ServiceCommandEffect,
        ServiceCommandSpec,
        ServiceExposureTier,
        ServiceHostCore,
        ServiceHostWorkspace,
        ServiceRpcNotificationHandler,
        ServiceRpcRegistrar,
        ServiceRpcRequestHandler,
        ServiceRegistry,
        ServiceSessionCompilationContext,
        SystemEvent,
        SystemEventBus,
        SystemEventPort,
        buildServiceIpcSyscallDefinitions;
import 'package:agent_shared_board/agent_shared_board.dart';
import 'package:agent_wire/agent_wire.dart';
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

/// Least-privilege mock host implementing ONLY [ServiceHostCore] and [ServiceHostWorkspace].
/// Does NOT implement `ServiceHostRuntime` or `ServiceHostExtensions` ([D-2307]).
class _MinimalSharedBoardHost implements ServiceHostCore, ServiceHostWorkspace {
  _MinimalSharedBoardHost({
    this.activeAgentHomeDir,
    DateTime Function()? clock,
    SystemEventBus? bus,
  })  : _clock = clock ?? DateTime.now,
        _eventBus = (bus ?? SystemEventBus()).scopeFor('shared_board');

  final DateTime Function() _clock;
  final SystemEventPort _eventBus;
  bool disposed = false;
  final List<({String method, Map<String, dynamic> params})> notifications =
      <({String method, Map<String, dynamic> params})>[];

  @override
  DateTime Function() get clock => _clock;

  @override
  bool get isDisposed => disposed;

  @override
  String? activeWorkspaceCwd;

  @override
  String? activeAgentHomeDir;

  @override
  SystemEventPort get eventBus => _eventBus;

  @override
  void sendNotification(String method, Map<String, dynamic> params) {
    notifications.add((method: method, params: params));
  }

  @override
  final JjRepositoryLockRegistry repoLockRegistry = JjRepositoryLockRegistry();

  @override
  String get jjExecutable => 'jj';

  @override
  Set<String> get knownAgentHomeDirs => <String>{
        ?activeAgentHomeDir,
      };

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async {
    final raw = params['agentHomeDir'];
    if (raw is String && raw.trim().isNotEmpty) {
      return raw.trim();
    }
    return activeAgentHomeDir;
  }

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) =>
      activeWorkspaceCwd;
}

class _FakeRpcRegistrar implements ServiceRpcRegistrar {
  final Map<String, ServiceRpcRequestHandler> requests =
      <String, ServiceRpcRequestHandler>{};
  final Map<String, ServiceRpcNotificationHandler> notifications =
      <String, ServiceRpcNotificationHandler>{};

  @override
  void registerRequest(String method, ServiceRpcRequestHandler handler) {
    if (requests.containsKey(method)) {
      throw StateError('Duplicate request handler: $method');
    }
    requests[method] = handler;
  }

  @override
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  ) {
    if (notifications.containsKey(method)) {
      throw StateError('Duplicate notification handler: $method');
    }
    notifications[method] = handler;
  }
}

class _FakeAuditSink implements AuditLogSink {
  final List<Map<String, dynamic>> records = <Map<String, dynamic>>[];

  @override
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  }) async {
    if (fileName == AuditLogger.syscallsFileName) {
      records.add(jsonDecode(encodedJsonLine) as Map<String, dynamic>);
    }
  }

  @override
  Future<void> flush() async {}
}

/// Minimal [ServiceCommandResolver] wrapping a single [SharedBoardSystemService]
/// manifest directly so Wave 2 tests can exercise `SyscallGate` 3-route execution,
/// Quota single consumption, and `invokedViaAlias` audit before `WP-3A` removes
/// `sys_shared_board_*` from `SyscallCatalog.coreEntries`.
class _ManifestResolver implements ServiceCommandResolver {
  _ManifestResolver({
    required this.service,
    required this.bindingContext,
  });

  final SharedBoardSystemService service;
  final ServiceCommandBindingContext bindingContext;

  ServiceCommandSpec? findSpec(String commandName) {
    for (final spec in service.manifest.commands) {
      if (spec.name == commandName) {
        return spec;
      }
    }
    return null;
  }

  @override
  List<ServiceSummaryRecord> listVisibleServices(
    ProcessControlBlock callerPcb,
  ) =>
      const <ServiceSummaryRecord>[];

  @override
  ServiceDescriptionRecord? describeVisibleService({
    required String serviceId,
    String? command,
    required ProcessControlBlock callerPcb,
  }) =>
      null;

  @override
  ResolvedServiceCommand? resolveCommand({
    required String serviceId,
    required String command,
    required ProcessControlBlock callerPcb,
  }) {
    if (serviceId != service.serviceId) {
      return null;
    }
    final spec = findSpec(command);
    if (spec == null) {
      return null;
    }
    return ResolvedServiceCommand(
      serviceId: serviceId,
      command: command,
      requiredRight: spec.requiredRight,
      kind: spec.displayKind,
      applyIoCap: spec.applyIoCap,
      cappedTextFields: spec.cappedTextFields,
      validateArgs: spec.validateArgs,
      normalizeArgs: spec.normalizeArgs,
      checkPreconditions: spec.checkPreconditions == null
          ? null
          : (pcb, args) => spec.checkPreconditions!(bindingContext, pcb, args),
      evaluatePolicy: spec.evaluatePolicy == null
          ? null
          : (pcb, args) => spec.evaluatePolicy!(bindingContext, pcb, args),
      resultSummaryBuilder: spec.resultSummaryBuilder,
      handler: (exec) => spec.handler(bindingContext, exec),
    );
  }
}

SyscallRequest _normalizeForTest(
  SharedBoardSystemService service,
  String toolName,
  Map<String, dynamic> rawArgs,
) {
  if (toolName == kSysServiceCallName) {
    return SyscallRequest(name: toolName, args: rawArgs);
  }
  for (final spec in service.manifest.commands) {
    if (spec.directToolNameFor(service.serviceId) == toolName) {
      return SyscallRequest(
        name: kSysServiceCallName,
        args: <String, dynamic>{
          'service': service.serviceId,
          'command': spec.name,
          'args': rawArgs,
        },
      );
    }
    if (spec.legacyAliases.contains(toolName)) {
      return SyscallRequest(
        name: kSysServiceCallName,
        args: <String, dynamic>{
          'service': service.serviceId,
          'command': spec.name,
          'args': rawArgs,
        },
        invokedViaAlias: toolName,
      );
    }
  }
  return SyscallRequest(name: toolName, args: rawArgs);
}

ProcessControlBlock _makePcb({
  required String workspaceHostRoot,
  int pid = 1,
  ProtectionRing ring = ProtectionRing.ring2,
  int maxSyscalls = 10,
  Set<CapRight> rights = const <CapRight>{CapRight.read, CapRight.writeCow},
}) {
  final cspace = CapabilityTable(
    initialEntries: <CapabilityEntry>[
      CapabilityEntry(
        handle: SharedBoardSystemService.kCapabilityHandle,
        resourceScope: SharedBoardSystemService.kCapabilityScope,
        rights: rights,
      ),
    ],
  );
  return ProcessControlBlock(
    pid: pid,
    name: 'lead-agent',
    ring: ring,
    cspace: cspace,
    quota: ResourceQuota(
      maxChildProcesses: 0,
      maxSyscallCountPerTurn: maxSyscalls,
    ),
    namespace: VfsNamespace(workspaceHostRoot: workspaceHostRoot),
    memory: VirtualContextMemory(
      sessionId: 'sess_sb_test',
      systemInstruction: PinnedSystemInstruction(
        instruction: 'Test OS rules',
        tools: const <SyscallToolSchema>[],
      ),
    ),
  );
}

KernelBootstrap _createBootstrap({
  required Directory workspaceDir,
  String? agentHomeDir,
  SessionRunPhase runPhase = SessionRunPhase.task,
  bool isConsultSession = false,
}) {
  final jjDir = Directory(p.join(workspaceDir.path, '.jj', 'repo', 'store'));
  if (!jjDir.existsSync()) {
    jjDir.createSync(recursive: true);
  }
  final bootstrap = KernelBootstrap.create(
    KernelBootstrapConfig(
      workspaceHostRoot: workspaceDir.path,
      agentHomeDir: agentHomeDir,
      startupModel: 'local-ollama/gemma4:12b',
      runPhaseOverride: runPhase,
      isConsultSession: isConsultSession,
      approvalHandler: PolicyApprovalHandler.alwaysAllow(),
    ),
  );
  addTearDown(bootstrap.dispose);
  return bootstrap;
}

void main() {
  group('[D-2303, D-2307] SharedBoardSystemService manifest & least privilege',
      () {
    test(
      'declares single ServiceManifest with 3 direct commands, 3 aliases, 5 RPCs, 1 notification, VFS subpath',
      () {
        final service = SharedBoardSystemService();
        final m = service.manifest;

        expect(m.serviceId, 'shared_board');
        expect(service.serviceId, 'shared_board');
        expect(m.version, '1.0.0');
        expect(m.botHomeReadOnlySubpaths, const <String>['shared_boards']);
        expect(m.botHomeWritableExceptions, isEmpty);
        expect(m.ownedSessionKeyPrefixes, isEmpty);
        expect(m.ownedWorkspacePrefixes, isEmpty);
        expect(m.usesServiceMaxStepsForOwnedWorkspaces, isFalse);

        expect(m.rpcMethods, <String>{
          AcpMethods.sharedBoardList,
          AcpMethods.sharedBoardGet,
          AcpMethods.sharedBoardSave,
          AcpMethods.sharedBoardSetActive,
          AcpMethods.sharedBoardDelete,
        });
        expect(m.rpcNotifications, <String>{
          AcpNotifications.sharedBoardEvent,
        });

        expect(m.commands.map((c) => c.name).toList(), <String>[
          'list',
          'read',
          'write',
        ]);
        for (final cmd in m.commands) {
          expect(cmd.exposureTier, ServiceExposureTier.direct);
          expect(cmd.applyIoCap, isFalse);
          expect(cmd.inputSchema['type'], 'object');
          expect(cmd.example, isNotNull);
          expect(
            jsonDecode(jsonEncode(cmd.example)),
            equals(cmd.example),
          );
        }

        expect(
          m.commands.map((c) => c.directToolNameFor(m.serviceId)).toList(),
          <String>[
            'shared_board_list',
            'shared_board_read',
            'shared_board_write',
          ],
        );
        expect(
          m.commands.expand((c) => c.legacyAliases).toList(),
          <String>[
            'sys_shared_board_list',
            'sys_shared_board_read',
            'sys_shared_board_write',
          ],
        );
        expect(m.commands[0].effect, ServiceCommandEffect.read);
        expect(m.commands[0].opensPassGateOnMutation, isFalse);
        expect(m.commands[1].effect, ServiceCommandEffect.read);
        expect(m.commands[1].opensPassGateOnMutation, isFalse);
        expect(m.commands[2].effect, ServiceCommandEffect.write);
        expect(m.commands[2].opensPassGateOnMutation, isTrue);

        // JSON round-trip of full manifest schema.
        final encoded = jsonEncode(m.toManifestSchemaJson());
        final decoded = jsonDecode(encoded) as Map<String, dynamic>;
        expect(decoded['serviceId'], 'shared_board');
        expect((decoded['commands'] as List).length, 3);
      },
    );

    test(
      'mounts via mountWith using ONLY ServiceHostCore and ServiceHostWorkspace',
      () async {
        final homeDir = _createTempDir('fm_sb_minhost_');
        final host = _MinimalSharedBoardHost(activeAgentHomeDir: homeDir.path);
        final service = SharedBoardSystemService();
        service.mountWith(core: host, workspace: host);

        final registrar = _FakeRpcRegistrar();
        service.registerRpcRoutes(registrar);
        expect(
          registrar.requests.keys.toSet(),
          SharedBoardSystemService.kRpcMethods,
        );

        // Invoke save RPC -> persists & emits notification via ServiceHostCore.
        final saveRes = await registrar.requests[AcpMethods.sharedBoardSave]!(
          <String, dynamic>{
            'boardId': 'notes',
            'title': 'Team Notes',
            'contentMarkdown': 'Hello minimal host',
          },
        ) as Map<String, dynamic>;
        expect(saveRes['created'], isTrue);
        expect(saveRes['activeBoardId'], 'notes');
        expect(host.notifications, hasLength(1));
        expect(
          host.notifications.single.method,
          AcpNotifications.sharedBoardEvent,
        );
        expect(host.notifications.single.params['eventKind'], 'board_created');

        // Verify persistence-before-notification on disk.
        final diskFile = File(p.join(homeDir.path, 'shared_boards', 'notes.md'));
        expect(diskFile.existsSync(), isTrue);
        expect(diskFile.readAsStringSync(), contains('Hello minimal host'));

        // list / get / set_active / delete RPCs.
        final listRes = await registrar.requests[AcpMethods.sharedBoardList]!(
          const <String, dynamic>{},
        ) as Map<String, dynamic>;
        expect((listRes['boards'] as List), hasLength(1));

        final getRes = await registrar.requests[AcpMethods.sharedBoardGet]!(
          const <String, dynamic>{'boardId': 'notes'},
        ) as Map<String, dynamic>;
        expect(
          (getRes['board'] as Map)['contentMarkdown'],
          'Hello minimal host',
        );

        final actRes =
            await registrar.requests[AcpMethods.sharedBoardSetActive]!(
          const <String, dynamic>{'boardId': 'notes'},
        ) as Map<String, dynamic>;
        expect(actRes['activeBoardId'], 'notes');

        final delRes = await registrar.requests[AcpMethods.sharedBoardDelete]!(
          const <String, dynamic>{'boardId': 'notes'},
        ) as Map<String, dynamic>;
        expect(delRes['deleted'], isTrue);

        await service.dispose();
      },
    );

    test(
      'RPC fails closed with SHARED_BOARD_REQUIRES_BOT_HOME when agentHomeDir is missing',
      () async {
        final host = _MinimalSharedBoardHost(activeAgentHomeDir: null);
        final service = SharedBoardSystemService()
          ..mountWith(core: host, workspace: host);
        addTearDown(service.dispose);
        final registrar = _FakeRpcRegistrar();
        service.registerRpcRoutes(registrar);

        await expectLater(
          () => registrar.requests[AcpMethods.sharedBoardList]!(
            const <String, dynamic>{},
          ),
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
      },
    );
  });

  group(
    '[D-2303] 3-route execution, Quota single consumption, invokedViaAlias, guards & LeadingPassStreamGate',
    () {
      test(
        'executes direct, legacy alias, and sys_service_call with single quota consumption and alias audit',
        () async {
          final homeDir = _createTempDir('fm_sb_3route_');
          final host = _MinimalSharedBoardHost(activeAgentHomeDir: homeDir.path);
          final service = SharedBoardSystemService()
            ..mountWith(core: host, workspace: host);
          addTearDown(service.dispose);

          final bootstrap = _createBootstrap(
            workspaceDir: homeDir,
            agentHomeDir: homeDir.path,
          );
          final bindingContext =
              ServiceCommandBindingContext(bootstrap: bootstrap);
          final resolver = _ManifestResolver(
            service: service,
            bindingContext: bindingContext,
          );
          final auditSink = _FakeAuditSink();
          final auditLogger = AuditLogger(
            workspaceHostRoot: homeDir.path,
            sessionId: 'sess_sb_test',
            sink: auditSink,
          );
          final processTable = KernelProcessTable();
          final pcb = _makePcb(
            workspaceHostRoot: homeDir.path,
            maxSyscalls: 10,
          );
          processTable.registerProcess(pcb);
          final gate = SyscallGate(
            processTable: processTable,
            approvalGate: ApprovalGate(
              handler: PolicyApprovalHandler.alwaysAllow(),
            ),
            ioCapper: IoPayloadCapper(
              workspaceHostRoot: homeDir.path,
              config: const IoCapConfig(),
            ),
            auditLogger: auditLogger,
            serviceCommandResolver: resolver,
          );
          for (final def in buildServiceIpcSyscallDefinitions(
            resolverProvider: () => resolver,
          )) {
            gate.registerSyscall(def);
          }

          final ctx = SyscallContext(
            pid: pcb.pid,
            capHandle: SharedBoardSystemService.kCapabilityHandle,
            sessionId: 'sess_sb_test',
          );

          // 1. Direct route: shared_board_write
          final r1 = await gate.invoke(
            ctx,
            _normalizeForTest(service, 'shared_board_write', <String, dynamic>{
              'mode': 'overwrite',
              'boardId': 'b1',
              'title': 'Board 1',
              'content': 'Line 1',
            }),
          );
          expect(r1.ok, isTrue, reason: r1.error?.message);
          expect(pcb.quotaUsage.syscallCountInTurn, 1);

          // 2. Legacy alias route: sys_shared_board_read
          final r2 = await gate.invoke(
            ctx,
            _normalizeForTest(
              service,
              'sys_shared_board_read',
              <String, dynamic>{'boardId': 'b1'},
            ),
          );
          expect(r2.ok, isTrue, reason: r2.error?.message);
          expect(pcb.quotaUsage.syscallCountInTurn, 2);
          expect(
            ((r2.value as Map)['board'] as Map)['contentMarkdown'],
            'Line 1',
          );

          // 3. Explicit sys_service_call route
          final r3 = await gate.invoke(
            ctx,
            _normalizeForTest(service, kSysServiceCallName, <String, dynamic>{
              'service': 'shared_board',
              'command': 'list',
              'args': const <String, dynamic>{},
            }),
          );
          expect(r3.ok, isTrue, reason: r3.error?.message);
          expect(pcb.quotaUsage.syscallCountInTurn, 3);
          expect(((r3.value as Map)['boards'] as List), hasLength(1));

          await auditLogger.flush();
          expect(auditSink.records, hasLength(3));
          expect(auditSink.records[0]['invokedViaAlias'], isNull);
          expect(
            auditSink.records[1]['invokedViaAlias'],
            'sys_shared_board_read',
          );
          expect(auditSink.records[2]['invokedViaAlias'], isNull);
        },
      );

      test(
        'enforces Ring 3, consult session, Mode A, and non-Task Phase access guards',
        () async {
          final homeDir = _createTempDir('fm_sb_guards_');
          final modeADir = _createTempDir('fm_sb_modea_');
          final host = _MinimalSharedBoardHost(activeAgentHomeDir: homeDir.path);
          final service = SharedBoardSystemService()
            ..mountWith(core: host, workspace: host);
          addTearDown(service.dispose);

          final botTaskCtx = ServiceCommandBindingContext(
            bootstrap: _createBootstrap(
              workspaceDir: homeDir,
              agentHomeDir: homeDir.path,
            ),
          );
          final botConsultCtx = ServiceCommandBindingContext(
            bootstrap: _createBootstrap(
              workspaceDir: homeDir,
              agentHomeDir: homeDir.path,
              isConsultSession: true,
            ),
          );
          final botRetroCtx = ServiceCommandBindingContext(
            bootstrap: _createBootstrap(
              workspaceDir: homeDir,
              agentHomeDir: homeDir.path,
              runPhase: SessionRunPhase.retrospective,
            ),
          );
          final modeACtx = ServiceCommandBindingContext(
            bootstrap: _createBootstrap(
              workspaceDir: modeADir,
              agentHomeDir: null,
            ),
          );

          Future<SyscallError?> check(
            ServiceCommandSpec spec,
            ServiceCommandBindingContext ctx,
            ProcessControlBlock pcb,
          ) =>
              spec.checkPreconditions!(ctx, pcb, const <String, dynamic>{});

          for (final spec in service.manifest.commands) {
            // Ring 3 denied.
            final ring3Err = await check(
              spec,
              botTaskCtx,
              _makePcb(
                workspaceHostRoot: homeDir.path,
                ring: ProtectionRing.ring3,
              ),
            );
            expect(ring3Err, isNotNull, reason: '${spec.name} must deny Ring 3');
            expect(ring3Err!.code, SyscallErrorCode.eperm);
            expect(ring3Err.reason, 'RING3_SYSCALL_DENIED');

            // Read-only consult session denied.
            final consultErr = await check(
              spec,
              botConsultCtx,
              _makePcb(workspaceHostRoot: homeDir.path),
            );
            expect(
              consultErr,
              isNotNull,
              reason: '${spec.name} must deny consult',
            );
            expect(consultErr!.code, SyscallErrorCode.eperm);
            expect(consultErr.reason, 'CONSULT_MUTATION_DENIED');

            // Mode A denied.
            final modeAErr = await check(
              spec,
              modeACtx,
              _makePcb(workspaceHostRoot: modeADir.path),
            );
            expect(modeAErr, isNotNull, reason: '${spec.name} must deny Mode A');
            expect(modeAErr!.code, SyscallErrorCode.eperm);

            // Non-Task Phase denied.
            final phaseErr = await check(
              spec,
              botRetroCtx,
              _makePcb(workspaceHostRoot: homeDir.path),
            );
            expect(
              phaseErr,
              isNotNull,
              reason: '${spec.name} must deny retrospective phase',
            );
            expect(phaseErr!.code, SyscallErrorCode.eperm);

            // Allowed in Bot Mode Task Phase Ring 2.
            final okErr = await check(
              spec,
              botTaskCtx,
              _makePcb(workspaceHostRoot: homeDir.path),
            );
            expect(
              okErr,
              isNull,
              reason: '${spec.name} should allow Bot task',
            );
          }
        },
      );

      test(
        'LeadingPassStreamGate stays closed for read/list and opens for write',
        () {
          final service = SharedBoardSystemService();
          final byTool = <String, bool>{
            for (final spec in service.manifest.commands)
              spec.directToolNameFor(service.serviceId)!:
                  spec.opensPassGateOnMutation,
          };
          final gate = LeadingPassStreamGate(
            passGateOpeningTools: const <String>{},
            opensPassGatePredicate: (name, _) => byTool[name] ?? false,
          );

          gate.beginTurn(suppressLeadingPassStream: true);
          final dispatched = <LlmStreamEvent>[];
          void dispatch(
            int _,
            LlmStreamEvent e,
            void Function(LlmStreamEvent)? _,
          ) =>
              dispatched.add(e);

          gate.handleStreamEvent(
            turnIndex: 0,
            event: LlmToolCallEvent(
              LlmToolCallSpec(
                id: '1',
                name: 'shared_board_list',
                arguments: const <String, dynamic>{},
              ),
            ),
            dispatch: dispatch,
          );
          expect(gate.isReleased, isFalse);

          gate.handleStreamEvent(
            turnIndex: 0,
            event: LlmToolCallEvent(
              LlmToolCallSpec(
                id: '2',
                name: 'shared_board_read',
                arguments: const <String, dynamic>{'boardId': 'b1'},
              ),
            ),
            dispatch: dispatch,
          );
          expect(gate.isReleased, isFalse);

          gate.handleStreamEvent(
            turnIndex: 0,
            event: LlmToolCallEvent(
              LlmToolCallSpec(
                id: '3',
                name: 'shared_board_write',
                arguments: const <String, dynamic>{
                  'mode': 'append',
                  'content': 'hi',
                },
              ),
            ),
            dispatch: dispatch,
          );
          expect(gate.isReleased, isTrue);
          expect(gate.mutatingToolCalled, isTrue);
        },
      );
    },
  );

  group(
    '[D-2305, D-2306] session contribution, workspace_switch rebind & dispose',
    () {
      test(
        'contributes capability in Bot non-consult and kGroupChatHint in Bot group chat only',
        () {
          final homeDir = _createTempDir('fm_sb_contrib_');
          final service = SharedBoardSystemService();
          final botRoots = ExecutionRoots(
            agentHomeDir: homeDir.path,
            personaId: 'coder',
            personaDir: p.join(homeDir.path, 'profiles', 'coder'),
            targetWorkspaceDir: homeDir.path,
            isTargetDerivedFromAgentHome: true,
          );
          final modeARoots = ExecutionRoots(
            agentHomeDir: null,
            personaId: null,
            personaDir: null,
            targetWorkspaceDir: homeDir.path,
            isTargetDerivedFromAgentHome: false,
          );

          final groupContrib = service.contributeToSession(
            ServiceSessionCompilationContext(
              roots: botRoots,
              stage: 3,
              isGroupChatSession: true,
              isConsultSession: false,
              sessionKey:
                  SessionKey(contextId: 'chat:group', personaId: 'coder'),
            ),
          );
          expect(groupContrib.extraServiceCapabilities, hasLength(1));
          expect(
            groupContrib.extraServiceCapabilities.single.resourceScope,
            'svc:shared_board',
          );
          expect(
            groupContrib.extraGroupChatActionHints,
            contains(SharedBoardSystemService.kGroupChatHint),
          );

          final directContrib = service.contributeToSession(
            ServiceSessionCompilationContext(
              roots: botRoots,
              stage: 3,
              isGroupChatSession: false,
              isConsultSession: false,
            ),
          );
          expect(directContrib.extraServiceCapabilities, hasLength(1));
          expect(directContrib.extraGroupChatActionHints, isEmpty);

          final consultContrib = service.contributeToSession(
            ServiceSessionCompilationContext(
              roots: botRoots,
              stage: 3,
              isGroupChatSession: false,
              isConsultSession: true,
            ),
          );
          expect(consultContrib.extraServiceCapabilities, isEmpty);

          final modeAContrib = service.contributeToSession(
            ServiceSessionCompilationContext(
              roots: modeARoots,
              stage: 3,
              isGroupChatSession: true,
              isConsultSession: false,
            ),
          );
          expect(modeAContrib.extraServiceCapabilities, isEmpty);
          expect(modeAContrib.extraGroupChatActionHints, isEmpty);
        },
      );

      test(
        'onBeforeWorkspaceSwitch pre-creates and binds coordinator; dispose is idempotent and suppresses notifications',
        () async {
          final homeA = _createTempDir('fm_sb_home_a_');
          final homeB = _createTempDir('fm_sb_home_b_');
          final host = _MinimalSharedBoardHost(activeAgentHomeDir: homeA.path);
          final service = SharedBoardSystemService()
            ..mountWith(core: host, workspace: host);

          final switchErr = await service.onBeforeWorkspaceSwitch(
            newCwd: homeB.path,
            newAgentHomeDir: homeB.path,
            detachBotHome: false,
          );
          expect(switchErr, isNull);
          final coordB = service.coordinatorRegistry.getExisting(homeB.path);
          expect(coordB, isNotNull);

          final writeRes = await coordB!.saveBoard(
            boardId: 'switched',
            title: 'Switched Home',
            contentMarkdown: 'Bound to B',
          );
          expect(writeRes.ok, isTrue);
          expect(host.notifications, hasLength(1));
          expect(
            host.notifications.single.params['agentHomeDir'],
            equals(p.normalize(p.absolute(homeB.path))),
          );

          // Idempotent dispose suppresses subsequent notifications.
          await service.dispose();
          await service.dispose();

          await coordB.saveBoard(
            boardId: 'after_dispose',
            title: 'After Dispose',
            contentMarkdown: 'Should not notify',
          );
          expect(host.notifications, hasLength(1));
        },
      );

      test(
        'registers in ServiceRegistry without collisions and applyContributionsToConfig wires VFS protection & group-chat hint',
        () async {
          final homeDir = _createTempDir('fm_sb_registry_');
          final service = SharedBoardSystemService();
          final registry = ServiceRegistry(
            <SharedBoardSystemService>[service],
          );
          expect(registry.manifestFor('shared_board'), isNotNull);

          final botRoots = ExecutionRoots(
            agentHomeDir: homeDir.path,
            personaId: 'coder',
            personaDir: p.join(homeDir.path, 'profiles', 'coder'),
            targetWorkspaceDir: homeDir.path,
            isTargetDerivedFromAgentHome: true,
          );
          final baseConfig = KernelBootstrapConfig(
            workspaceHostRoot: homeDir.path,
            agentHomeDir: homeDir.path,
            personaId: 'coder',
            executionRoots: botRoots,
            enableStage3Team: true,
            isGroupChatSession: true,
          );
          final applied = registry.applyContributionsToConfig(
            baseConfig,
            ServiceSessionCompilationContext(
              roots: botRoots,
              stage: 3,
              isGroupChatSession: true,
              isConsultSession: false,
              sessionKey:
                  SessionKey(contextId: 'chat:group', personaId: 'coder'),
            ),
          );
          expect(
            applied.extraBotHomeReadOnlySubpaths,
            contains('/workspace/shared_boards'),
          );
          expect(
            applied.extraGroupChatActionHints,
            contains(SharedBoardSystemService.kGroupChatHint),
          );
          expect(
            applied.extraServiceCapabilities
                .map((c) => c.resourceScope)
                .toList(),
            contains('svc:shared_board'),
          );

          await service.dispose();
        },
      );
    },
  );

  group('[D-2406] SharedBoardSystemService SystemEventBus publishing', () {
    test(
      'publishes all 5 shared_board.* events with persistence-before-emit and ACP notification compatibility',
      () async {
        final homeDir = _createTempDir('fm_sb_eventbus_');
        final bus = SystemEventBus();
        addTearDown(bus.dispose);

        final received = <SystemEvent>[];
        final observedDiskStateAtEmit = <String, String?>{};
        final sub = bus.subscribe('shared_board.*', (event) {
          received.add(event);
          final boardFile =
              File(p.join(homeDir.path, 'shared_boards', 'notes.md'));
          final activeFile =
              File(p.join(homeDir.path, 'shared_boards', '_active.json'));
          observedDiskStateAtEmit[event.topic] = jsonEncode(<String, dynamic>{
            'boardExists': boardFile.existsSync(),
            'boardText':
                boardFile.existsSync() ? boardFile.readAsStringSync() : null,
            'activeExists': activeFile.existsSync(),
            'activeText':
                activeFile.existsSync() ? activeFile.readAsStringSync() : null,
          });
        });
        addTearDown(sub.cancel);

        final host = _MinimalSharedBoardHost(
          activeAgentHomeDir: homeDir.path,
          bus: bus,
        );
        final service = SharedBoardSystemService()
          ..mountWith(core: host, workspace: host);
        addTearDown(service.dispose);

        final coordinator = service.getOrCreateCoordinator(homeDir.path);

        // 1. board_created
        final createRes = await coordinator.saveBoard(
          boardId: 'notes',
          title: 'Notes',
          contentMarkdown: 'v1 content',
          actorType: 'bot',
          actorId: 'coder',
        );
        expect(createRes.ok, isTrue);

        // 2. board_updated
        final updateRes = await coordinator.saveBoard(
          boardId: 'notes',
          title: 'Notes',
          contentMarkdown: 'v2 content',
          actorType: 'bot',
          actorId: 'coder',
        );
        expect(updateRes.ok, isTrue);

        // 3. board_cleared
        final clearRes = await coordinator.writeBoard(
          mode: 'clear',
          boardId: 'notes',
          actorType: 'bot',
          actorId: 'coder',
        );
        expect(clearRes.ok, isTrue);

        // 4. board_activated
        final activateRes = await coordinator.setActiveBoard(
          'notes',
          actorType: 'human',
          actorId: 'human',
        );
        expect(activateRes.ok, isTrue);

        // 5. board_deleted
        final deleteRes = await coordinator.deleteBoard(
          'notes',
          actorType: 'human',
          actorId: 'human',
        );
        expect(deleteRes.ok, isTrue);

        // Verify all 5 topics in FIFO order, sourceServiceId, and payload keys.
        const expectedTopics = <String>[
          'shared_board.board_created',
          'shared_board.board_updated',
          'shared_board.board_cleared',
          'shared_board.board_activated',
          'shared_board.board_deleted',
        ];
        expect(received.map((e) => e.topic).toList(), expectedTopics);
        expect(host.notifications, hasLength(5));

        for (var i = 0; i < received.length; i++) {
          final evt = received[i];
          final notif = host.notifications[i];
          expect(evt.sourceServiceId, 'shared_board');
          expect(notif.method, AcpNotifications.sharedBoardEvent);
          expect(evt.payload, equals(notif.params));
          expect(
            evt.payload.keys.toSet(),
            containsAll(<String>[
              'eventKind',
              'agentHomeDir',
              'activeBoardId',
              'board',
              'actorType',
              'actorId',
              'timestampUtc',
            ]),
          );
        }

        // Verify persistence-before-emit observed inside subscriber callbacks.
        final createdDisk = jsonDecode(
          observedDiskStateAtEmit['shared_board.board_created']!,
        ) as Map<String, dynamic>;
        expect(createdDisk['boardExists'], isTrue);
        expect(createdDisk['boardText'], contains('v1 content'));

        final updatedDisk = jsonDecode(
          observedDiskStateAtEmit['shared_board.board_updated']!,
        ) as Map<String, dynamic>;
        expect(updatedDisk['boardExists'], isTrue);
        expect(updatedDisk['boardText'], contains('v2 content'));

        final clearedDisk = jsonDecode(
          observedDiskStateAtEmit['shared_board.board_cleared']!,
        ) as Map<String, dynamic>;
        expect(clearedDisk['boardExists'], isTrue);
        expect(clearedDisk['boardText'], isNot(contains('v2 content')));

        final activatedDisk = jsonDecode(
          observedDiskStateAtEmit['shared_board.board_activated']!,
        ) as Map<String, dynamic>;
        expect(activatedDisk['activeExists'], isTrue);
        expect(activatedDisk['activeText'], contains('notes'));

        final deletedDisk = jsonDecode(
          observedDiskStateAtEmit['shared_board.board_deleted']!,
        ) as Map<String, dynamic>;
        expect(deletedDisk['boardExists'], isFalse);
      },
    );

    test(
      'suppresses shared_board.* events and ACP notifications after dispose() or host disposal',
      () async {
        final homeDir = _createTempDir('fm_sb_eventbus_dispose_');
        final bus = SystemEventBus();
        addTearDown(bus.dispose);

        final received = <SystemEvent>[];
        final sub = bus.subscribe('shared_board.*', received.add);
        addTearDown(sub.cancel);

        final host = _MinimalSharedBoardHost(
          activeAgentHomeDir: homeDir.path,
          bus: bus,
        );
        final service = SharedBoardSystemService()
          ..mountWith(core: host, workspace: host);

        final coordinator = service.getOrCreateCoordinator(homeDir.path);
        await coordinator.saveBoard(
          boardId: 'before',
          title: 'Before',
          contentMarkdown: 'ok',
        );
        expect(received, hasLength(1));
        expect(host.notifications, hasLength(1));

        // Suppress when host is disposed.
        host.disposed = true;
        await coordinator.saveBoard(
          boardId: 'host_disposed',
          title: 'Host Disposed',
          contentMarkdown: 'suppressed',
        );
        expect(received, hasLength(1));
        expect(host.notifications, hasLength(1));

        // Suppress after service.dispose() even if host is not marked disposed.
        host.disposed = false;
        await service.dispose();
        await coordinator.saveBoard(
          boardId: 'service_disposed',
          title: 'Service Disposed',
          contentMarkdown: 'suppressed',
        );
        expect(received, hasLength(1));
        expect(host.notifications, hasLength(1));
      },
    );
  });
}
