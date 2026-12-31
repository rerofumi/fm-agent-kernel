import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:agent_conference/agent_conference.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void _runJjSync(String dirPath, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $dirPath (${res.exitCode}): ${res.stderr}',
    );
  }
}

void _initJjRepo(String dirPath, {String initialFile = 'README.md'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'Convene Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'conv@example.com'],
  );
  final file = File(p.join(dirPath, initialFile));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync('# Init\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'init']);
}

void _initBotHome(
  String botHomePath, {
  List<String> subPersonas = const <String>['architect', 'reviewer'],
}) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nDefault\n');
  File(p.join(botHomePath, 'AGENTS.md'))
      .writeAsStringSync('# Agents\nDefault\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead"\nicon: "preset:lead"\n',
  );

  for (final name in subPersonas) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync('# Memory\n$name\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

class _RecordedLlmCall {
  const _RecordedLlmCall({
    required this.model,
    required this.allMessagesText,
    required this.lastUserMessage,
    this.imageCount = 0,
  });

  final String model;
  final String allMessagesText;
  final String lastUserMessage;
  final int imageCount;
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver({
    required this.onChat,
    this.providerId = LlmProviderId.localOllama,
  });

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    _RecordedLlmCall recorded,
  ) onChat;

  @override
  final LlmProviderId providerId;

  final List<_RecordedLlmCall> calls = <_RecordedLlmCall>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final allText =
        request.prompt.messages.map((m) => m.content).join('\n---MSG---\n');
    final imageCount = request.prompt.messages.fold<int>(
      0,
      (sum, msg) => sum + msg.images.length,
    );
    final recorded = _RecordedLlmCall(
      model: request.model.canonicalId,
      allMessagesText: allText,
      lastUserMessage: request.prompt.messages.last.content,
      imageCount: imageCount,
    );
    calls.add(recorded);
    final events = await onChat(request, recorded);
    for (final event in events) {
      if (cancelToken?.isCancelled ?? false) {
        return;
      }
      yield event;
    }
  }
}

List<LlmStreamEvent> _textEvents(
  String text, {
  int promptTokens = 24,
  int completionTokens = 12,
}) =>
    <LlmStreamEvent>[
      LlmTextDelta(text),
      LlmDoneEvent(
        LlmChatResponse(
          content: text,
          usage: LlmUsageTelemetry(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            durationMs: 4,
          ),
        ),
      ),
    ];

List<LlmStreamEvent> _toolCallEvents(
  List<LlmToolCallSpec> toolCalls, {
  int promptTokens = 50,
  int completionTokens = 20,
}) =>
    <LlmStreamEvent>[
      LlmDoneEvent(
        LlmChatResponse(
          content: '',
          toolCalls: toolCalls,
          usage: LlmUsageTelemetry(
            promptTokens: promptTokens,
            completionTokens: completionTokens,
            durationMs: 4,
          ),
        ),
      ),
    ];

class _FakeConferenceHost implements SystemServiceHost {
  _FakeConferenceHost({
    required this.actorManager,
    required this.activeWorkspaceCwd,
    required this.activeAgentHomeDir,
    SystemEventBus? bus,
    DateTime Function()? clock,
  })  : _clock = clock ?? DateTime.now,
        _eventBus = (bus ?? SystemEventBus()).scopeFor('conference');

  final DateTime Function() _clock;
  final SystemEventPort _eventBus;
  bool disposed = false;

  final List<({String method, Map<String, dynamic> params})> notifications =
      <({String method, Map<String, dynamic> params})>[];
  final List<PersonaUsageGuard> personaUsageGuards = <PersonaUsageGuard>[];
  GroupChatRpcDelegate? registeredGroupChatDelegate;

  @override
  final ActorSessionManager actorManager;

  @override
  String? activeWorkspaceCwd;

  @override
  String? activeAgentHomeDir;

  @override
  DateTime Function() get clock => _clock;

  @override
  bool get isDisposed => disposed;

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

  @override
  void registerPersonaUsageGuard(PersonaUsageGuard guard) {
    personaUsageGuards.add(guard);
  }

  RuntimeDecisionEvaluationPort? _decisionEvaluationPort;

  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort =>
      _decisionEvaluationPort;

  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) {
    _decisionEvaluationPort = port;
  }

  @override
  void registerGroupChatRpcDelegate(GroupChatRpcDelegate delegate) {
    if (registeredGroupChatDelegate != null) {
      throw StateError('Duplicate GroupChatRpcDelegate');
    }
    registeredGroupChatDelegate = delegate;
  }

  @override
  void registerTaskBoundRpcDelegate(TaskBoundRpcDelegate delegate) {}

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeRpcRegistrar implements ServiceRpcRegistrar {
  final Map<String, ServiceRpcRequestHandler> requests =
      <String, ServiceRpcRequestHandler>{};
  final Map<String, ServiceRpcNotificationHandler> notifications =
      <String, ServiceRpcNotificationHandler>{};

  @override
  void registerRequest(String method, ServiceRpcRequestHandler handler) {
    if (requests.containsKey(method)) {
      throw StateError('Duplicate RPC: $method');
    }
    requests[method] = handler;
  }

  @override
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  ) {
    notifications[method] = handler;
  }
}

String _extractSpeaker(String promptText) {
  final match = RegExp(r'Your personaId:\s*@([a-zA-Z0-9_-]+)').firstMatch(
    promptText,
  );
  return match?.group(1) ?? 'unknown';
}

Future<SyscallResult<Map<String, dynamic>>> _invokeSyscall(
  KernelBootstrap bootstrap,
  String name,
  Map<String, dynamic> args, {
  Pid? pid,
  CancellationToken? cancelToken,
}) {
  return bootstrap.syscallGate.invoke(
    SyscallContext(
      pid: pid ?? bootstrap.pcb.pid,
      sessionId: bootstrap.sessionId,
      capHandle: bootstrap.capHandle,
      cancelToken: cancelToken,
    ),
    SyscallRequest(name: name, args: args),
  );
}

void main() {
  late Directory tempRoot;
  late String botHome;
  late String workspace;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('agent_conf_svc_test_');
    botHome = p.join(tempRoot.path, 'bot_home');
    workspace = p.join(tempRoot.path, 'workspace');
    _initBotHome(botHome);
    _initJjRepo(workspace);
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group(
    'ConferenceSystemService manifest, lifecycle, guards & EventBus ([D-2704])',
    () {
      test(
        'declares expected manifest, JSON round-trips schema, mounts with facades, registers guards & RPCs, and disposes idempotently',
        () async {
          final bus = SystemEventBus();
          final capturedEvents = <SystemEvent>[];
          bus.subscribe('conference.*', capturedEvents.add);

          final driver = _ScriptedLlmDriver(
            onChat: (req, rec) async {
              final speaker = _extractSpeaker(rec.lastUserMessage);
              return _textEvents('Opinion from @$speaker.');
            },
          );
          final queue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final sessionManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: JjRepositoryLockRegistry(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
              ),
            ),
          );
          final host = _FakeConferenceHost(
            actorManager: sessionManager,
            activeWorkspaceCwd: workspace,
            activeAgentHomeDir: botHome,
            bus: bus,
          );
          final service = ConferenceSystemService();
          final manifest = service.manifest;

          expect(manifest.serviceId, 'conference');
          expect(manifest.version, '1.0.0');
          expect(
            manifest.ownedSessionKeyPrefixes,
            equals(<String>{'chat:group', 'conference:'}),
          );
          expect(manifest.ownedWorkspacePrefixes, isEmpty);
          expect(
            manifest.rpcMethods,
            equals(<String>{
              AcpMethods.groupChatSend,
              AcpMethods.groupChatCancel,
            }),
          );
          expect(
            manifest.rpcNotifications,
            equals(<String>{AcpNotifications.chatEvent}),
          );
          expect(manifest.commands, hasLength(1));
          final cmd = manifest.commands.single;
          expect(cmd.name, 'conference_convene');
          expect(cmd.exposureTier, ServiceExposureTier.discoverable);
          expect(cmd.effect, ServiceCommandEffect.read);
          expect(cmd.requiredRight, CapRight.read);
          expect(cmd.opensPassGateOnMutation, isFalse);
          expect(cmd.legacyAliases, isEmpty);
          expect(cmd.example, isNotNull);

          // Full manifest JSON round-trip check
          final manifestJson = manifest.toManifestSchemaJson();
          expect(jsonDecode(jsonEncode(manifestJson)), equals(manifestJson));

          // Mount & register RPCs
          service.mountWith(
            core: host,
            workspace: host,
            runtime: host,
            extensions: host,
          );
          expect(host.registeredGroupChatDelegate, same(service));
          expect(host.personaUsageGuards, hasLength(1));

          final registrar = _FakeRpcRegistrar();
          service.registerRpcRoutes(registrar);
          expect(
            registrar.requests.keys.toSet(),
            equals(<String>{
              AcpMethods.groupChatSend,
              AcpMethods.groupChatCancel,
            }),
          );

          // Idle status & job checks
          expect(service.isGroupDiscussionActive(botHome), isFalse);
          expect(await service.hasActiveBotHomeJobs(botHome), isFalse);
          final idleStatus =
              (service.contributeStatus()['serviceStatus']
                  as Map<String, dynamic>)['conference'];
          expect(
            idleStatus,
            equals(<String, dynamic>{
              'activeGroupDiscussions': 0,
              'activeConveneRuns': 0,
            }),
          );

          // Trigger group_chat_send via RPC and observe conference.round.{started,completed}
          final rpcResult =
              await registrar.requests[AcpMethods.groupChatSend]!(
            <String, dynamic>{
              'message': '@architect review storage',
              'protocol': 'delphi',
              'maxBotTurns': 3,
            },
          ) as Map<String, dynamic>;
          expect(rpcResult['ok'], isTrue);
          expect(rpcResult['protocol'], 'delphi');

          final topics = capturedEvents.map((e) => e.topic).toList();
          expect(
            topics,
            containsAllInOrder(<String>[
              'conference.round.started',
              'conference.round.completed',
            ]),
          );
          final completedPayload = capturedEvents
              .firstWhere((e) => e.topic == 'conference.round.completed')
              .payload;
          expect(completedPayload['source'], 'group_chat');
          expect(completedPayload['protocol'], 'delphi');
          expect(
            jsonDecode(jsonEncode(completedPayload)),
            equals(completedPayload),
          );

          // Idempotent dispose
          await service.dispose();
          await service.dispose();
          await sessionManager.dispose();
        },
      );

      test(
        'PersonaUsageGuard rejects PERSONA_IN_USE and hasActiveBotHomeJobs returns true during active chat:group round',
        () async {
          final enteredFirstTurn = Completer<void>();
          final releaseFirstTurn = Completer<void>();

          final driver = _ScriptedLlmDriver(
            onChat: (req, rec) async {
              if (!enteredFirstTurn.isCompleted) {
                enteredFirstTurn.complete();
                await releaseFirstTurn.future;
              }
              return _textEvents('Done from architect.');
            },
          );
          final queue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final sessionManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: JjRepositoryLockRegistry(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
              ),
            ),
          );
          final host = _FakeConferenceHost(
            actorManager: sessionManager,
            activeWorkspaceCwd: workspace,
            activeAgentHomeDir: botHome,
          );
          final service = ConferenceSystemService()..onMount(host);

          final roundFuture = service.orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: '@architect please evaluate',
            protocol: ConferenceProtocol.delphi,
            maxBotTurns: 2,
          );

          await enteredFirstTurn.future;

          expect(service.isGroupDiscussionActive(botHome), isTrue);
          expect(await service.hasActiveBotHomeJobs(botHome), isTrue);
          final activeStatus =
              (service.contributeStatus()['serviceStatus']
                      as Map<String, dynamic>)['conference']
                  as Map<String, dynamic>;
          expect(activeStatus['activeGroupDiscussions'], 1);

          final guard = host.personaUsageGuards.single;
          final archErr = await guard(
            agentHomeDir: botHome,
            canonicalPersonaId: 'architect',
          );
          expect(archErr, isNotNull);
          expect(archErr!.code, SyscallErrorCode.econflict);
          expect(archErr.reason, 'PERSONA_IN_USE');

          // Non-participating persona ('reviewer' was not mentioned in delphi) is allowed
          final nonParticipantErr = await guard(
            agentHomeDir: botHome,
            canonicalPersonaId: 'reviewer',
          );
          expect(nonParticipantErr, isNull);

          releaseFirstTurn.complete();
          final res = await roundFuture;
          expect(res.ok, isTrue);

          expect(service.isGroupDiscussionActive(botHome), isFalse);
          expect(await service.hasActiveBotHomeJobs(botHome), isFalse);
          expect(
            await guard(agentHomeDir: botHome, canonicalPersonaId: 'architect'),
            isNull,
          );

          await service.dispose();
          await sessionManager.dispose();
        },
      );
    },
  );

  group('conference_convene via sys_service_* & isolation ([D-2708], [D-2709])', () {
    KernelBootstrap createParentBootstrap({
      required ConferenceSystemService service,
      required LlmDriver driver,
      required ProviderExecutionQueue queue,
      String? agentHomeDir,
      String contextId = 'chat:direct:default',
      SessionRunPhase runPhase = SessionRunPhase.task,
      bool isGroupChatSession = false,
      bool isConsultSession = false,
      bool forceGrantConferenceCap = false,
      bool enableStage2Multiprocess = false,
    }) {
      final registry = ServiceRegistry(<SystemService>[service]);
      final roots = agentHomeDir != null
          ? ExecutionRootsResolver.resolve(
              cwd: workspace,
              agentHomeDir: agentHomeDir,
              personaId: 'default',
            ).value!
          : ExecutionRootsResolver.resolve(cwd: workspace).value!;
      final sessionKey = SessionKey(
        personaId: agentHomeDir != null ? 'default' : 'mode_a',
        contextId: contextId,
      );
      final baseConfig = KernelBootstrapConfig(
        workspaceHostRoot: workspace,
        agentHomeDir: agentHomeDir,
        personaId: agentHomeDir != null ? 'default' : null,
        executionRoots: roots,
        runPhaseOverride: runPhase,
        isGroupChatSession: isGroupChatSession,
        isConsultSession: isConsultSession,
        enableStage2Multiprocess: enableStage2Multiprocess,
        llmDrivers: <LlmProviderId, LlmDriver>{
          LlmProviderId.localOllama: driver,
        },
        providerExecutionQueue: queue,
        serviceRegistry: registry,
      );
      var config = registry.applyContributionsToConfig(
        baseConfig,
        ServiceSessionCompilationContext(
          roots: roots,
          stage: enableStage2Multiprocess ? 2 : 1,
          isGroupChatSession: isGroupChatSession,
          isConsultSession: isConsultSession,
          sessionKey: sessionKey,
        ),
      );
      if (forceGrantConferenceCap) {
        config = config.copyWith(
          extraServiceCapabilities: <CapabilityEntry>[
            ...config.extraServiceCapabilities,
            CapabilityEntry(
              handle: ConferenceSystemService.kCapabilityHandle,
              resourceScope: ConferenceSystemService.kCapabilityScope,
              rights: const <CapRight>{CapRight.read},
            ),
          ],
        );
      }
      return KernelBootstrap.create(config);
    }

    test(
      'supports sys_service_list -> sys_service_describe -> sys_service_call for delphi (default + strict Stage 1 isolation), debate, and brainstorm with JSON round-trip and zero chat:group/session pollution',
      () async {
        final bus = SystemEventBus();
        final capturedEvents = <SystemEvent>[];
        bus.subscribe('conference.*', capturedEvents.add);

        final stage1SecretBySpeaker = <String, String>{
          'architect': 'SECRET_ARCH_ALPHA_901',
          'reviewer': 'SECRET_REV_BETA_902',
        };
        final recordedStage1Prompts = <String, String>{};

        final driver = _ScriptedLlmDriver(
          onChat: (req, rec) async {
            final speaker = _extractSpeaker(rec.lastUserMessage);
            if (rec.lastUserMessage
                .contains('Stage 1 (Independent Evaluation)')) {
              recordedStage1Prompts[speaker] = rec.allMessagesText;
              final secret =
                  stage1SecretBySpeaker[speaker] ?? 'OPINION_$speaker';
              return _textEvents('Independent view from @$speaker: $secret');
            }
            if (rec.lastUserMessage.contains('Stage 2 (Synthesis)')) {
              return _textEvents(
                'Synthesized conclusion: adopt WAL with strict backups.',
              );
            }
            if (rec.lastUserMessage.contains('Role: proponent')) {
              return _textEvents('Proponent case: strong throughput.');
            }
            if (rec.lastUserMessage.contains('Role: opponent')) {
              return _textEvents(
                'Opponent critique: operational complexity.',
              );
            }
            if (rec.lastUserMessage.contains('Role: adjudicator')) {
              return _textEvents(
                'Adjudicator ruling: proceed with staged rollout.',
              );
            }
            if (rec.lastUserMessage.contains('Round-Robin Check')) {
              return _textEvents('[PASS]');
            }
            return _textEvents('Brainstorm contribution from @$speaker.');
          },
        );

        final queue = ProviderExecutionQueue(
          configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
        );
        final sessionManager = ActorSessionManager(
          providerQueue: queue,
          repoLockRegistry: JjRepositoryLockRegistry(),
        );
        final host = _FakeConferenceHost(
          actorManager: sessionManager,
          activeWorkspaceCwd: workspace,
          activeAgentHomeDir: botHome,
          bus: bus,
        );
        final service = ConferenceSystemService()..onMount(host);

        final parent = createParentBootstrap(
          service: service,
          driver: driver,
          queue: queue,
          agentHomeDir: botHome,
        );

        // 1. sys_service_list
        final listRes = await _invokeSyscall(
          parent,
          'sys_service_list',
          const <String, dynamic>{},
        );
        expect(listRes.ok, isTrue);
        final services = (listRes.value!['services'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        final confEntry = services.firstWhere(
          (s) => s['id'] == 'conference',
        );
        expect(confEntry['visibleCommandCount'], 1);

        // 2. sys_service_describe
        final descRes = await _invokeSyscall(
          parent,
          'sys_service_describe',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
          },
        );
        expect(descRes.ok, isTrue);
        final cmdDetail = descRes.value!['command'] as Map<String, dynamic>;
        expect(cmdDetail['name'], 'conference_convene');
        expect(cmdDetail['exposureTier'], 'discoverable');
        expect(
          (cmdDetail['inputSchema'] as Map<String, dynamic>)['type'],
          'object',
        );
        expect(cmdDetail['example'], isNotNull);
        expect(
          jsonDecode(jsonEncode(descRes.value!)),
          equals(descRes.value!),
        );

        // 3a. sys_service_call: default protocol -> delphi
        final delphiRes = await _invokeSyscall(
          parent,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{
              'topic': 'JSONL vs SQLite WAL?',
              'participants': <String>['architect', 'reviewer'],
              'defaultResponderPersonaId': 'default',
              'maxBotTurns': 4,
            },
          },
        );
        expect(delphiRes.ok, isTrue);
        final delphiVal = delphiRes.value!;
        expect(delphiVal['protocol'], 'delphi');
        expect(
          (delphiVal['contextId'] as String).startsWith('conference:convene:'),
          isTrue,
        );
        expect(delphiVal['stopReason'], 'delphi_synthesized');
        expect(delphiVal['botTurnsExecuted'], 3);
        expect(
          delphiVal['speakers'],
          equals(<String>['architect', 'reviewer', 'default']),
        );
        expect(delphiVal['conclusion'], contains('Synthesized conclusion'));
        // Strict JSON round-trip
        expect(jsonDecode(jsonEncode(delphiVal)), equals(delphiVal));

        // Verify Stage 1 anti-anchoring isolation in conference_convene delphi
        expect(
          recordedStage1Prompts['architect'],
          isNot(contains('SECRET_REV_BETA_902')),
        );
        expect(
          recordedStage1Prompts['reviewer'],
          isNot(contains('SECRET_ARCH_ALPHA_901')),
        );

        // 3b. sys_service_call: debate
        final debateRes = await _invokeSyscall(
          parent,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{
              'topic': 'Should we introduce strict schema versioning?',
              'protocol': 'debate',
              'participants': <String>['default', 'architect', 'reviewer'],
              'maxBotTurns': 3,
            },
          },
        );
        expect(debateRes.ok, isTrue);
        expect(debateRes.value!['protocol'], 'debate');
        expect(debateRes.value!['stopReason'], 'debate_adjudicated');
        expect(
          debateRes.value!['speakers'],
          equals(<String>['architect', 'reviewer', 'default']),
        );
        expect(
          debateRes.value!['conclusion'],
          contains('Adjudicator ruling'),
        );
        expect(
          jsonDecode(jsonEncode(debateRes.value!)),
          equals(debateRes.value!),
        );

        // 3c. sys_service_call: brainstorm
        final bsRes = await _invokeSyscall(
          parent,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{
              'topic': 'Quick sanity check on rollout plan',
              'protocol': 'brainstorm',
              'participants': <String>['architect', 'reviewer'],
              'maxBotTurns': 4,
            },
          },
        );
        expect(bsRes.ok, isTrue);
        expect(bsRes.value!['protocol'], 'brainstorm');
        expect(bsRes.value!['stopReason'], 'converged_all_pass');
        expect(bsRes.value!['passCount'], 1);
        expect(
          jsonDecode(jsonEncode(bsRes.value!)),
          equals(bsRes.value!),
        );

        // Zero pollution checks: chat:group timeline, chat_event notifications, .agent_os/sessions/
        final timeline = await ChatTimelineStore(stateRootDir: botHome)
            .loadRecent(ChatTimelineStore.groupStreamContextId, limit: 50);
        expect(timeline, isEmpty);
        expect(host.notifications, isEmpty);
        final sessionsDir = Directory(p.join(botHome, '.agent_os', 'sessions'));
        final sessionFiles = sessionsDir.existsSync()
            ? sessionsDir.listSync(recursive: true).whereType<File>().toList()
            : <File>[];
        expect(sessionFiles, isEmpty);

        // EventBus emitted conference.round.{started,completed} with source: 'convene'
        final conveneCompleted = capturedEvents
            .where(
              (e) =>
                  e.topic == 'conference.round.completed' &&
                  e.payload['source'] == 'convene',
            )
            .toList();
        expect(conveneCompleted, hasLength(3));

        await parent.dispose();
        await service.dispose();
        await sessionManager.dispose();
      },
    );

    test(
      'does not deadlock under single-slot ProviderExecutionQueue (maxConcurrent: 1), consumes single parent syscall quota, records audit attribution, and does not conflict with active chat:group',
      () async {
        var parentCallCount = 0;

        final groupTurnEntered = Completer<void>();
        final releaseGroupTurn = Completer<void>();

        final driver = _ScriptedLlmDriver(
          onChat: (req, rec) async {
            if (rec.lastUserMessage.contains('[Group Chat Room: chat:group]') &&
                rec.lastUserMessage.contains('HUMAN_ACTIVE_GROUP_MSG')) {
              if (!groupTurnEntered.isCompleted) {
                groupTurnEntered.complete();
                await releaseGroupTurn.future;
              }
              return _textEvents('Human group reply done.');
            }
            if (rec.lastUserMessage
                .contains('Stage 1 (Independent Evaluation)')) {
              final speaker = _extractSpeaker(rec.lastUserMessage);
              return _textEvents('Convene opinion from @$speaker.');
            }
            if (rec.lastUserMessage.contains('Stage 2 (Synthesis)')) {
              return _textEvents('Convene final synthesis.');
            }
            // Parent LeadAgent turn
            parentCallCount += 1;
            if (parentCallCount == 1) {
              return _toolCallEvents(<LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'call_convene_1',
                  name: 'sys_service_call',
                  arguments: <String, dynamic>{
                    'service': 'conference',
                    'command': 'conference_convene',
                    'args': <String, dynamic>{
                      'topic': 'Choose cache eviction policy',
                      'protocol': 'delphi',
                      'participants': <String>['architect', 'reviewer'],
                      'maxBotTurns': 3,
                    },
                  },
                ),
              ]);
            }
            return _textEvents(
              'Parent final answer based on convene synthesis.',
            );
          },
        );

        final singleSlotQueue = ProviderExecutionQueue(
          configuredMaxConcurrency: const <String, int>{'local-ollama': 1},
        );
        final groupQueue = ProviderExecutionQueue(
          configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
        );
        final sessionManager = ActorSessionManager(
          providerQueue: groupQueue,
          repoLockRegistry: JjRepositoryLockRegistry(),
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
            ),
          ),
        );
        final host = _FakeConferenceHost(
          actorManager: sessionManager,
          activeWorkspaceCwd: workspace,
          activeAgentHomeDir: botHome,
        );
        final service = ConferenceSystemService()..onMount(host);

        // Start an active human chat:group round concurrently
        final activeHumanGroup = service.orchestrator.sendGroupMessage(
          cwd: workspace,
          agentHomeDir: botHome,
          userText: '@architect HUMAN_ACTIVE_GROUP_MSG',
          protocol: ConferenceProtocol.brainstorm,
          maxBotTurns: 1,
        );
        await groupTurnEntered.future;
        expect(service.isGroupDiscussionActive(botHome), isTrue);

        // Run parent LeadAgent -> conference_convene -> parent final answer
        // strictly under singleSlotQueue (maxConcurrent: 1)!
        final parent = createParentBootstrap(
          service: service,
          driver: driver,
          queue: singleSlotQueue,
          agentHomeDir: botHome,
        );

        final turnResult = await parent.leadAgent
            .runTurn(userInput: 'Please convene a mini-conference and advise.')
            .timeout(const Duration(seconds: 15));

        expect(turnResult.ok, isTrue);
        expect(
          turnResult.finalText,
          contains('Parent final answer based on convene synthesis.'),
        );

        await parent.auditLogger.flush();

        // Audit attribution: read actual syscalls.jsonl for parent session
        final auditFile = File(
          p.join(
            botHome,
            '.agent_os',
            'logs',
            parent.sessionId,
            'syscalls.jsonl',
          ),
        );
        expect(auditFile.existsSync(), isTrue);
        final auditRecords = auditFile
            .readAsLinesSync()
            .where((l) => l.trim().isNotEmpty)
            .map((l) => jsonDecode(l) as Map<String, dynamic>)
            .toList();
        final serviceCallRecords = auditRecords
            .where((r) => r['syscallName'] == 'sys_service_call')
            .toList();
        expect(serviceCallRecords, hasLength(1));
        expect(serviceCallRecords.single['serviceId'], 'conference');
        expect(
          serviceCallRecords.single['serviceCommand'],
          'conference_convene',
        );

        // Parent syscall quota consumed: 2 sys_llm_chat + 1 sys_service_call = 3 total syscalls
        // (NOT inflated by the 3 child participant turns!)
        expect(parent.pcb.quotaUsage.totalSyscallsExecuted, 3);

        releaseGroupTurn.complete();
        final groupRes = await activeHumanGroup;
        expect(groupRes.ok, isTrue);

        await parent.dispose();
        await service.dispose();
        await sessionManager.dispose();
      },
    );

    test(
      'enforces 3-layer Fail-Closed recursion & privilege blocking across chat:group, conference:*, consult:*, Mode A, Bootstrap Phase, Ring 3, and inside conference:convene:* child sessions',
      () async {
        final childAttemptResults =
            <String, SyscallResult<Map<String, dynamic>>>{};

        final driver = _ScriptedLlmDriver(
          onChat: (req, rec) async {
            final speaker = _extractSpeaker(rec.lastUserMessage);
            if (rec.lastUserMessage
                .contains('Stage 1 (Independent Evaluation)')) {
              return _textEvents('Child opinion from @$speaker.');
            }
            return _textEvents('OK');
          },
        );

        final queue = ProviderExecutionQueue(
          configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
        );
        final sessionManager = ActorSessionManager(
          providerQueue: queue,
          repoLockRegistry: JjRepositoryLockRegistry(),
        );
        final host = _FakeConferenceHost(
          actorManager: sessionManager,
          activeWorkspaceCwd: workspace,
          activeAgentHomeDir: botHome,
        );
        final service = ConferenceSystemService()..onMount(host);

        final forbiddenCases = <({
          String label,
          String? agentHomeDir,
          String contextId,
          SessionRunPhase runPhase,
          bool isGroupChatSession,
          bool isConsultSession,
        })>[
          (
            label: 'chat:group',
            agentHomeDir: botHome,
            contextId: 'chat:group',
            runPhase: SessionRunPhase.task,
            isGroupChatSession: true,
            isConsultSession: false,
          ),
          (
            label: 'conference:convene:*',
            agentHomeDir: botHome,
            contextId: 'conference:convene:nested1',
            runPhase: SessionRunPhase.task,
            isGroupChatSession: true,
            isConsultSession: false,
          ),
          (
            label: 'consult:*',
            agentHomeDir: botHome,
            contextId: 'consult:architect',
            runPhase: SessionRunPhase.task,
            isGroupChatSession: false,
            isConsultSession: true,
          ),
          (
            label: 'Mode A',
            agentHomeDir: null,
            contextId: 'chat:main',
            runPhase: SessionRunPhase.task,
            isGroupChatSession: false,
            isConsultSession: false,
          ),
          (
            label: 'Bootstrap Phase',
            agentHomeDir: botHome,
            contextId: 'chat:direct:default',
            runPhase: SessionRunPhase.bootstrap,
            isGroupChatSession: false,
            isConsultSession: false,
          ),
        ];

        for (final tc in forbiddenCases) {
          // Layer 1 + Layer 2: hidden from sys_service_list & denied by sys_service_call
          final normalBoot = createParentBootstrap(
            service: service,
            driver: driver,
            queue: queue,
            agentHomeDir: tc.agentHomeDir,
            contextId: tc.contextId,
            runPhase: tc.runPhase,
            isGroupChatSession: tc.isGroupChatSession,
            isConsultSession: tc.isConsultSession,
          );
          final listRes = await _invokeSyscall(
            normalBoot,
            'sys_service_list',
            const <String, dynamic>{},
          );
          if (listRes.ok) {
            final svcs = (listRes.value!['services'] as List<dynamic>)
                .cast<Map<String, dynamic>>();
            expect(
              svcs.any((s) => s['id'] == 'conference'),
              isFalse,
              reason: 'Layer 1 must hide conference in ${tc.label}',
            );
          }

          final callRes = await _invokeSyscall(
            normalBoot,
            'sys_service_call',
            const <String, dynamic>{
              'service': 'conference',
              'command': 'conference_convene',
              'args': <String, dynamic>{'topic': 'Blocked test'},
            },
          );
          expect(
            callRes.ok,
            isFalse,
            reason: 'Layer 1/2 must deny conference_convene in ${tc.label}',
          );
          await normalBoot.dispose();

          // Layer 3 defense-in-depth: even with forged capability, checkPreconditions & handler deny EPERM
          final forgedBoot = createParentBootstrap(
            service: service,
            driver: driver,
            queue: queue,
            agentHomeDir: tc.agentHomeDir,
            contextId: tc.contextId,
            runPhase: tc.runPhase,
            isGroupChatSession: tc.isGroupChatSession,
            isConsultSession: tc.isConsultSession,
            forceGrantConferenceCap: true,
          );
          final cmdSpec = service.manifest.commands.single;
          final bindingCtx = ServiceCommandBindingContext(
            bootstrap: forgedBoot,
            sessionId: forgedBoot.sessionId,
            sessionKey: SessionKey(
              personaId: tc.agentHomeDir != null ? 'default' : 'mode_a',
              contextId: tc.contextId,
            ),
          );
          final preErr = await cmdSpec.checkPreconditions!(
            bindingCtx,
            forgedBoot.pcb,
            const <String, dynamic>{'topic': 'Forged attempt'},
          );
          expect(
            preErr,
            isNotNull,
            reason: 'Layer 3 checkPreconditions must deny ${tc.label}',
          );
          expect(preErr!.code, SyscallErrorCode.eperm);

          final directHandlerRes = await cmdSpec.handler(
            bindingCtx,
            SyscallExecutionContext(
              syscallName: 'sys_service_call',
              pcb: forgedBoot.pcb,
              args: const <String, dynamic>{'topic': 'Forged attempt'},
              context: SyscallContext(
                pid: forgedBoot.pcb.pid,
                sessionId: forgedBoot.sessionId,
                capHandle: forgedBoot.capHandle,
              ),
              syscallSeq: 1,
            ),
          );
          expect(
            directHandlerRes.ok,
            isFalse,
            reason: 'Layer 3 handler must deny ${tc.label}',
          );
          expect(directHandlerRes.error!.code, SyscallErrorCode.eperm);
          await forgedBoot.dispose();
        }

        // Ring 3 child PCB denied at Layer 2 & Layer 3
        final ring2Boot = createParentBootstrap(
          service: service,
          driver: driver,
          queue: queue,
          agentHomeDir: botHome,
          enableStage2Multiprocess: true,
        );
        final ring3Pcb = ProcessControlBlock(
          pid: 2,
          parentPid: 1,
          name: 'ring3-worker',
          ring: ProtectionRing.ring3,
          cspace: ring2Boot.pcb.cspace,
          quota: ring2Boot.pcb.quota,
          namespace: ring2Boot.namespace,
          memory: ring2Boot.pcb.memory,
        );
        final regRes = ring2Boot.processTable.registerProcess(ring3Pcb);
        expect(regRes.ok, isTrue);

        final ring3Call = await _invokeSyscall(
          ring2Boot,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{'topic': 'Ring 3 attempt'},
          },
          pid: ring3Pcb.pid,
        );
        expect(ring3Call.ok, isFalse);

        final cmdSpec = service.manifest.commands.single;
        final ring3Direct = await cmdSpec.handler(
          ServiceCommandBindingContext(
            bootstrap: ring2Boot,
            sessionId: ring2Boot.sessionId,
          ),
          SyscallExecutionContext(
            syscallName: 'sys_service_call',
            pcb: ring3Pcb,
            args: const <String, dynamic>{'topic': 'Ring 3 direct'},
            context: SyscallContext(
              pid: ring3Pcb.pid,
              sessionId: ring2Boot.sessionId,
              capHandle: ring2Boot.capHandle,
            ),
            syscallSeq: 1,
          ),
        );
        expect(ring3Direct.ok, isFalse);
        expect(ring3Direct.error!.code, SyscallErrorCode.eperm);
        expect(ring3Direct.error!.reason, 'RING3_SYSCALL_DENIED');

        // Inside an actual conference:convene:* child bootstrap:
        // both `sys_service_call(conference_convene)` AND `sys_ask_persona` MUST fail closed!
        final inspectingRunner = ConferenceConveneRunner(
          bootstrapFactory: (childCfg) {
            final childBoot = KernelBootstrap.create(childCfg);
            expect(childBoot.isGroupChatSession, isTrue);
            expect(childBoot.isConsultSession, isTrue);
            expect(
              childBoot.pcb.cspace.entries
                  .where((e) => e.resourceScope.startsWith('svc:')),
              isEmpty,
            );
            unawaited(
              _invokeSyscall(
                childBoot,
                'sys_service_call',
                const <String, dynamic>{
                  'service': 'conference',
                  'command': 'conference_convene',
                  'args': <String, dynamic>{'topic': 'Nested convene'},
                },
              ).then((r) => childAttemptResults['nested_convene'] = r),
            );
            unawaited(
              _invokeSyscall(
                childBoot,
                sysAskPersonaName,
                const <String, dynamic>{
                  'personaId': 'reviewer',
                  'question': 'Nested consult',
                },
              ).then((r) => childAttemptResults['nested_consult'] = r),
            );
            return childBoot;
          },
        );
        final probeHost = _FakeConferenceHost(
          actorManager: sessionManager,
          activeWorkspaceCwd: workspace,
          activeAgentHomeDir: botHome,
        );
        final probeService = ConferenceSystemService(
          conveneRunner: inspectingRunner,
        )..onMount(probeHost);
        final probeParent = createParentBootstrap(
          service: probeService,
          driver: driver,
          queue: queue,
          agentHomeDir: botHome,
        );
        final probeRes = await _invokeSyscall(
          probeParent,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{
              'topic': 'Probe child isolation',
              'participants': <String>['architect'],
              'defaultResponderPersonaId': 'architect',
              'maxBotTurns': 1,
            },
          },
        );
        expect(probeRes.ok, isTrue);
        await Future<void>.delayed(const Duration(milliseconds: 50));
        expect(childAttemptResults['nested_convene']?.ok, isFalse);
        expect(childAttemptResults['nested_consult']?.ok, isFalse);

        await probeParent.dispose();
        await probeService.dispose();
        await ring2Boot.dispose();
        await service.dispose();
        await sessionManager.dispose();
      },
    );

    test(
      'recovers partial answer on mini-budget quota_reached, propagates parent cancelToken, enforces PersonaUsageGuard & hasActiveBotHomeJobs during convene, and rejects invalid args with zero side effects',
      () async {
        final conveneTurnEntered = Completer<void>();
        final releaseConveneTurn = Completer<void>();

        final driver = _ScriptedLlmDriver(
          onChat: (req, rec) async {
            final speaker = _extractSpeaker(rec.lastUserMessage);
            if (speaker == 'architect' &&
                rec.lastUserMessage.contains('GUARD_CHECK_TOPIC')) {
              if (!conveneTurnEntered.isCompleted) {
                conveneTurnEntered.complete();
                await releaseConveneTurn.future;
              }
              return _textEvents('Arch done after guard check.');
            }
            if (rec.lastUserMessage.contains('QUOTA_TOPIC')) {
              // Exceed ConferenceConveneBudget.maxTotalTokens (16384) on first response
              return _textEvents(
                'Partial answer before mini-budget exhaustion.',
                promptTokens: 12000,
                completionTokens: 5000,
              );
            }
            return _textEvents('Normal response from @$speaker.');
          },
        );

        final queue = ProviderExecutionQueue(
          configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
        );
        final sessionManager = ActorSessionManager(
          providerQueue: queue,
          repoLockRegistry: JjRepositoryLockRegistry(),
        );
        final host = _FakeConferenceHost(
          actorManager: sessionManager,
          activeWorkspaceCwd: workspace,
          activeAgentHomeDir: botHome,
        );
        final service = ConferenceSystemService()..onMount(host);
        final parent = createParentBootstrap(
          service: service,
          driver: driver,
          queue: queue,
          agentHomeDir: botHome,
        );

        // 1. Invalid argument validation (zero LLM calls)
        final invalidCases = <({
          Map<String, dynamic> args,
          String expectedReason,
        })>[
          (
            args: const <String, dynamic>{'topic': '   '},
            expectedReason: 'EMPTY_CONFERENCE_TOPIC',
          ),
          (
            args: const <String, dynamic>{
              'topic': 'Valid',
              'protocol': 'unknown_proto',
            },
            expectedReason: 'INVALID_CONFERENCE_PROTOCOL',
          ),
          (
            args: const <String, dynamic>{
              'topic': 'Valid',
              'maxBotTurns': 13,
            },
            expectedReason: 'INVALID_MAX_BOT_TURNS',
          ),
          (
            args: const <String, dynamic>{
              'topic': 'Valid',
              'participants': <String>[],
            },
            expectedReason: 'INVALID_PARTICIPANTS',
          ),
          (
            args: const <String, dynamic>{
              'topic': 'Valid',
              'participants': <String>['nonexistent_persona'],
            },
            expectedReason: 'PERSONA_NOT_FOUND',
          ),
        ];

        for (final ic in invalidCases) {
          final res = await _invokeSyscall(
            parent,
            'sys_service_call',
            <String, dynamic>{
              'service': 'conference',
              'command': 'conference_convene',
              'args': ic.args,
            },
          );
          expect(res.ok, isFalse);
          expect(res.error!.reason, ic.expectedReason);
        }
        expect(driver.calls, isEmpty);

        // 2. Mini-budget quota_reached partial recovery (does not crash conference)
        final quotaRes = await _invokeSyscall(
          parent,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{
              'topic': 'QUOTA_TOPIC',
              'participants': <String>['architect'],
              'defaultResponderPersonaId': 'architect',
              'maxBotTurns': 1,
            },
          },
        );
        expect(quotaRes.ok, isTrue);
        final quotaTurns = (quotaRes.value!['turns'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(quotaTurns.single['status'], 'quota_reached');
        expect(
          quotaTurns.single['text'],
          contains('Partial answer before mini-budget exhaustion.'),
        );

        // 3. Active convene enforces PersonaUsageGuard (PERSONA_IN_USE) & hasActiveBotHomeJobs
        final guardCallFuture = _invokeSyscall(
          parent,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{
              'topic': 'GUARD_CHECK_TOPIC',
              'participants': <String>['architect'],
              'defaultResponderPersonaId': 'architect',
              'maxBotTurns': 1,
            },
          },
        );
        await conveneTurnEntered.future;

        expect(await service.hasActiveBotHomeJobs(botHome), isTrue);
        final activeStatus =
            (service.contributeStatus()['serviceStatus']
                    as Map<String, dynamic>)['conference']
                as Map<String, dynamic>;
        expect(activeStatus['activeConveneRuns'], 1);
        final guardErr = await host.personaUsageGuards.single(
          agentHomeDir: botHome,
          canonicalPersonaId: 'ARCHITECT',
        );
        expect(guardErr, isNotNull);
        expect(guardErr!.reason, 'PERSONA_IN_USE');

        releaseConveneTurn.complete();
        final guardCallRes = await guardCallFuture;
        expect(guardCallRes.ok, isTrue);
        expect(await service.hasActiveBotHomeJobs(botHome), isFalse);

        // 4. Parent cancelToken propagation (cancels running convene cooperatively)
        final liveCancelSource = CancellationTokenSource();
        final cancelTurnEntered = Completer<void>();
        final cancelDriver = _ScriptedLlmDriver(
          onChat: (req, rec) async {
            if (!cancelTurnEntered.isCompleted) {
              cancelTurnEntered.complete();
            }
            await liveCancelSource.token.onCancel;
            return _textEvents('Should not finish');
          },
        );
        final cancelParent = createParentBootstrap(
          service: service,
          driver: cancelDriver,
          queue: queue,
          agentHomeDir: botHome,
        );
        final cancelCallFuture = _invokeSyscall(
          cancelParent,
          'sys_service_call',
          const <String, dynamic>{
            'service': 'conference',
            'command': 'conference_convene',
            'args': <String, dynamic>{
              'topic': 'Cancel while running',
              'participants': <String>['architect'],
              'defaultResponderPersonaId': 'architect',
              'maxBotTurns': 1,
            },
          },
          cancelToken: liveCancelSource.token,
        );
        await cancelTurnEntered.future;
        liveCancelSource.cancel('parent_stop');
        final cancelRes = await cancelCallFuture;
        expect(cancelRes.ok, isTrue);
        expect(cancelRes.value!['stopReason'], 'cancelled');
        await cancelParent.dispose();

        await parent.dispose();
        await service.dispose();
        await sessionManager.dispose();
      },
    );
  });

  group(
    'Brainstorm round-robin Decision intent gate & Fail-Open ([D-3012], [D-3013])',
    () {
      Uint8List buildMinimalPngBytes({int seed = 7}) {
        final raw = Uint8List.fromList(<int>[
          0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
          0x00, 0x00, 0x00, 0x0D,
          0x49, 0x48, 0x44, 0x52,
          0x00, 0x00, 0x00, 0x01,
          0x00, 0x00, 0x00, 0x01,
          0x08, 0x02, 0x00, 0x00, 0x00,
          0x90, 0x77, 0x53, 0xDE,
          0x00, 0x00, 0x00, 0x0C,
          0x49, 0x44, 0x41, 0x54,
          0x08, 0xD7, 0x63, (seed & 0xFF), 0x00, 0x00, 0x00, 0x00, 0x00,
          0x05, 0x00, 0x01,
          0x00, 0x00, 0x00, 0x00,
          0x00, 0x00, 0x00, 0x00,
          0x49, 0x45, 0x4E, 0x44,
          0xAE, 0x42, 0x60, 0x82,
        ]);
        var crc = 0xFFFFFFFF;
        for (final byte in raw.sublist(37, 53)) {
          crc ^= byte;
          for (var i = 0; i < 8; i++) {
            crc = (crc & 1) != 0 ? ((crc >>> 1) ^ 0xEDB88320) : (crc >>> 1);
          }
        }
        ByteData.sublistView(raw)
            .setUint32(53, (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF, Endian.big);
        return raw;
      }

      test(
        'low probability triggers 0-LLM lightweight [PASS], high probability invokes generative turn, and unread image pointer is preserved for later @mention ([D-1713], [D-3013])',
        () async {
          final llmSpeakers = <String>[];
          final imageCountsBySpeaker = <String, int>{};
          final driver = _ScriptedLlmDriver(
            providerId: LlmProviderId.openai,
            onChat: (req, rec) async {
              final speaker = _extractSpeaker(rec.lastUserMessage);
              llmSpeakers.add(speaker);
              imageCountsBySpeaker[speaker] = rec.imageCount;
              if (speaker == 'default') {
                return _textEvents('Initial summary from @default.');
              }
              if (speaker == 'reviewer') {
                return _textEvents(
                  'I spotted a subtle diagram detail; @architect please verify.',
                );
              }
              if (speaker == 'architect') {
                return _textEvents(
                  'Checked the attached diagram and confirmed the layout.',
                );
              }
              return _textEvents('[PASS]');
            },
          );
          final queue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'openai': 2},
          );
          final sessionManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: JjRepositoryLockRegistry(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                envLoader: LlmEnvLoader(
                  processEnvironment: const <String, String>{
                    'OPENAI_API_KEY': 'sk-test-conference',
                  },
                  currentDirectoryPath: tempRoot.path,
                ),
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.openai: driver,
                },
              ),
            ),
          );

          final gatePort = _StubDecisionEvaluationPort(
            available: true,
            onEvaluate: (query) async {
              // First round-robin candidate `@architect` gets low probability -> lightweight [PASS].
              // Second candidate `@reviewer` gets high probability -> generative turn + @architect mention.
              // Subsequent round-robin checks get low probability -> converge.
              if (query.instructions.contains('@reviewer') &&
                  !llmSpeakers.contains('reviewer')) {
                return const RuntimeDecisionPredicateOutcome(
                  probability: 0.88,
                  confidence: 0.91,
                  resolvedModel: 'local-ollama/d3:4b',
                  promptTokens: 64,
                );
              }
              return const RuntimeDecisionPredicateOutcome(
                probability: 0.12,
                confidence: 0.85,
                resolvedModel: 'local-ollama/d3:4b',
                promptTokens: 48,
              );
            },
          );

          final events = <GroupChatEvent>[];
          final orchestrator = GroupChatOrchestrator(
            sessionManager: sessionManager,
            onEvent: events.add,
            decisionPortProvider: () => gatePort,
          );

          final res = await orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Please inspect this architecture diagram.',
            rawImages: <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'image',
                'mimeType': 'image/png',
                'data': base64Encode(buildMinimalPngBytes()),
              },
            ],
            modelOverride: 'openai/gpt-4o',
            maxBotTurns: 6,
          );

          expect(res.ok, isTrue);
          final value = res.value!;
          expect(value.stopReason, 'converged_all_pass');
          expect(value.botTurnCount, 3); // default, reviewer, architect
          expect(value.passCount, greaterThanOrEqualTo(3));

          // Generative LLM was NOT called for `@architect` during round-robin [PASS];
          // it was only called once when `@reviewer` explicitly @mentioned `@architect`.
          expect(llmSpeakers, equals(<String>['default', 'reviewer', 'architect']));

          // Critical [D-1713] invariant: `@architect` still received the unread image
          // when later @mentioned, proving lightweight [PASS] did NOT advance
          // `lastCommittedImageIndexByPersona['architect']`.
          expect(imageCountsBySpeaker['default'], 1);
          expect(imageCountsBySpeaker['reviewer'], 1);
          expect(imageCountsBySpeaker['architect'], 1);

          // Verify Decision gate queries metadata & stateText contents.
          expect(gatePort.queries, isNotEmpty);
          for (final q in gatePort.queries) {
            expect(q.callerTag, 'conference.round_robin_intent');
            expect(q.questionId, 'should_speak');
            expect(q.priority, ExecutionPriority.high);
            expect(q.stateText, contains('Persona profile summary:'));
          }
          final firstArchitectQuery = gatePort.queries.firstWhere(
            (q) => q.instructions.contains('@architect'),
          );
          expect(
            firstArchitectQuery.stateText,
            contains('Unseen timeline image attachments count: 1'),
          );

          // Verify `checking_intent` -> `passed` speaking_state events emitted for lightweight [PASS].
          final passedArchitectEvents = events.where(
            (e) =>
                e.eventKind == 'speaking_state' &&
                e.personaId == 'architect' &&
                e.activity == 'passed',
          );
          expect(passedArchitectEvents, isNotEmpty);

          await orchestrator.dispose();
          await sessionManager.dispose();
        },
      );

      test(
        'never invokes Decision gate on explicit @mention turns, delphi protocol, or debate protocol ([D-3013])',
        () async {
          final driver = _ScriptedLlmDriver(
            onChat: (req, rec) async {
              final speaker = _extractSpeaker(rec.lastUserMessage);
              if (rec.lastUserMessage.contains('Reply with exact token `[PASS]`')) {
                return _textEvents('[PASS]');
              }
              return _textEvents('Structured response from @$speaker.');
            },
          );
          final queue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final sessionManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: JjRepositoryLockRegistry(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
              ),
            ),
          );
          final gatePort = _StubDecisionEvaluationPort(
            available: true,
            onEvaluate: (_) async => const RuntimeDecisionPredicateOutcome(
              probability: 0.05,
              resolvedModel: 'local-ollama/d3:4b',
              promptTokens: 32,
            ),
          );
          final orchestrator = GroupChatOrchestrator(
            sessionManager: sessionManager,
            decisionPortProvider: () => gatePort,
          );

          // 1. Explicit @mention with maxBotTurns: 1 -> 0 gate calls (mention turn never gated).
          final mentionRes = await orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: '@architect please answer directly.',
            maxBotTurns: 1,
          );
          expect(mentionRes.ok, isTrue);
          expect(gatePort.availabilityChecks, 0);
          expect(gatePort.queries, isEmpty);

          // 2. Delphi protocol -> 0 gate calls across all stages.
          final delphiRes = await orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Evaluate trade-offs via delphi.',
            protocol: 'delphi',
            maxBotTurns: 4,
          );
          expect(delphiRes.ok, isTrue);
          expect(delphiRes.value!.stopReason, 'delphi_synthesized');
          expect(gatePort.availabilityChecks, 0);
          expect(gatePort.queries, isEmpty);

          // 3. Debate protocol -> 0 gate calls across all phases.
          final debateRes = await orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Debate caching strategy.',
            protocol: 'debate',
            maxBotTurns: 4,
          );
          expect(debateRes.ok, isTrue);
          expect(debateRes.value!.stopReason, 'debate_adjudicated');
          expect(gatePort.availabilityChecks, 0);
          expect(gatePort.queries, isEmpty);

          await orchestrator.dispose();
          await sessionManager.dispose();
        },
      );

      test(
        'ConferenceSystemService wires lazy decisionPortProvider independent of mount order and makes 0 HTTP calls when unmounted or unavailable ([D-3012], [D-3013])',
        () async {
          final llmSpeakers = <String>[];
          final driver = _ScriptedLlmDriver(
            onChat: (req, rec) async {
              final speaker = _extractSpeaker(rec.lastUserMessage);
              llmSpeakers.add(speaker);
              if (rec.lastUserMessage.contains('[PASS]')) {
                return _textEvents('[PASS]');
              }
              return _textEvents('Answer from @$speaker.');
            },
          );
          final queue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final sessionManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: JjRepositoryLockRegistry(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
              ),
            ),
          );
          final host = _FakeConferenceHost(
            actorManager: sessionManager,
            activeWorkspaceCwd: workspace,
            activeAgentHomeDir: botHome,
          );

          // Mount Conference BEFORE Decision port exists on host (mount-order independence).
          expect(host.decisionEvaluationPort, isNull);
          final service = ConferenceSystemService()..onMount(host);

          // Phase 1: port == null -> falls through to generative [PASS] checks.
          final resNull = await service.orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Round 1 without decision port.',
            maxBotTurns: 4,
          );
          expect(resNull.ok, isTrue);
          expect(resNull.value!.stopReason, 'converged_all_pass');
          expect(llmSpeakers, equals(<String>['default', 'architect', 'reviewer']));

          // Phase 2: port mounted later but unavailable for scope -> 0 evaluate calls.
          llmSpeakers.clear();
          final unavailablePort = _StubDecisionEvaluationPort(
            available: false,
            onEvaluate: (_) async => throw StateError('must not be called'),
          );
          host.setDecisionEvaluationPort(unavailablePort);
          final resUnavail = await service.orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Round 2 with unavailable decision port.',
            maxBotTurns: 4,
          );
          expect(resUnavail.ok, isTrue);
          expect(resUnavail.value!.stopReason, 'converged_all_pass');
          expect(unavailablePort.availabilityChecks, 2);
          expect(unavailablePort.queries, isEmpty);
          expect(llmSpeakers, equals(<String>['default', 'architect', 'reviewer']));

          // Phase 3: port becomes available AFTER mount -> lazy getter picks it up,
          // suppressing generative LLM calls for round-robin candidates.
          llmSpeakers.clear();
          final availablePort = _StubDecisionEvaluationPort(
            available: true,
            onEvaluate: (_) async => const RuntimeDecisionPredicateOutcome(
              probability: 0.08,
              resolvedModel: 'local-ollama/d3:4b',
              promptTokens: 20,
            ),
          );
          host.setDecisionEvaluationPort(availablePort);
          final resAvail = await service.orchestrator.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Round 3 with late-mounted available decision port.',
            maxBotTurns: 4,
          );
          expect(resAvail.ok, isTrue);
          expect(resAvail.value!.stopReason, 'converged_all_pass');
          expect(availablePort.queries, hasLength(2));
          expect(llmSpeakers, equals(<String>['default']));

          await service.dispose();
          await sessionManager.dispose();
        },
      );

      test(
        'Fail-Open fallback to generative [PASS] flow on null outcome (timeout/HTTP 500) and thrown exception, and halts cleanly on cancellation ([D-3013])',
        () async {
          final llmSpeakers = <String>[];
          final driver = _ScriptedLlmDriver(
            onChat: (req, rec) async {
              final speaker = _extractSpeaker(rec.lastUserMessage);
              llmSpeakers.add(speaker);
              if (rec.lastUserMessage.contains('[PASS]')) {
                return _textEvents('[PASS]');
              }
              return _textEvents('Initial answer from @$speaker.');
            },
          );
          final queue = ProviderExecutionQueue(
            configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
          );
          final sessionManager = ActorSessionManager(
            providerQueue: queue,
            repoLockRegistry: JjRepositoryLockRegistry(),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
              ),
            ),
          );

          // Case A: evaluatePredicateOrNull returns null (e.g. timeout or HTTP 500).
          final nullPort = _StubDecisionEvaluationPort(
            available: true,
            onEvaluate: (_) async => null,
          );
          final orchNull = GroupChatOrchestrator(
            sessionManager: sessionManager,
            decisionPortProvider: () => nullPort,
          );
          final resNull = await orchNull.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Fail-Open null case.',
            maxBotTurns: 4,
          );
          expect(resNull.ok, isTrue);
          expect(resNull.value!.stopReason, 'converged_all_pass');
          expect(nullPort.queries, hasLength(2));
          expect(llmSpeakers, equals(<String>['default', 'architect', 'reviewer']));
          await orchNull.dispose();

          // Case B: evaluatePredicateOrNull throws an unexpected exception.
          llmSpeakers.clear();
          final throwingPort = _StubDecisionEvaluationPort(
            available: true,
            onEvaluate: (_) async => throw StateError('simulated transport crash'),
          );
          final orchThrow = GroupChatOrchestrator(
            sessionManager: sessionManager,
            decisionPortProvider: () => throwingPort,
          );
          final resThrow = await orchThrow.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Fail-Open exception case.',
            maxBotTurns: 4,
          );
          expect(resThrow.ok, isTrue);
          expect(resThrow.value!.stopReason, 'converged_all_pass');
          expect(throwingPort.queries, hasLength(2));
          expect(llmSpeakers, equals(<String>['default', 'architect', 'reviewer']));
          await orchThrow.dispose();

          // Case C: cancellation during Decision gate halts cleanly without calling LLM.
          llmSpeakers.clear();
          final gateEntered = Completer<void>();
          late GroupChatOrchestrator orchCancel;
          final cancelPort = _StubDecisionEvaluationPort(
            available: true,
            onEvaluate: (query) async {
              if (!gateEntered.isCompleted) {
                gateEntered.complete();
              }
              await query.cancelToken?.onCancel;
              return null;
            },
          );
          orchCancel = GroupChatOrchestrator(
            sessionManager: sessionManager,
            decisionPortProvider: () => cancelPort,
          );
          final cancelFuture = orchCancel.sendGroupMessage(
            cwd: workspace,
            agentHomeDir: botHome,
            userText: 'Cancel during gate.',
            maxBotTurns: 4,
          );
          await gateEntered.future;
          expect(orchCancel.cancelActiveDiscussion(botHome), isTrue);
          final resCancel = await cancelFuture;
          expect(resCancel.ok, isTrue);
          expect(resCancel.value!.stopReason, 'cancelled');
          expect(llmSpeakers, equals(<String>['default']));
          await orchCancel.dispose();

          await sessionManager.dispose();
        },
      );
    },
  );
}

class _StubDecisionEvaluationPort implements RuntimeDecisionEvaluationPort {
  _StubDecisionEvaluationPort({
    required this.available,
    required this.onEvaluate,
  });

  final bool available;
  final Future<RuntimeDecisionPredicateOutcome?> Function(
    RuntimeDecisionPredicateQuery query,
  ) onEvaluate;

  int availabilityChecks = 0;
  final List<RuntimeDecisionPredicateQuery> queries =
      <RuntimeDecisionPredicateQuery>[];

  @override
  bool isAvailableForScope({
    required String cwd,
    String? agentHomeDir,
  }) {
    availabilityChecks += 1;
    return available;
  }

  @override
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) {
    queries.add(query);
    return onEvaluate(query);
  }
}
