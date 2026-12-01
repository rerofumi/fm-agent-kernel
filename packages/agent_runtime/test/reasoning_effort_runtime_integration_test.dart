import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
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

void _initJjRepo(String dirPath, {String initialFile = 'main.txt'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP3 Tester'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp3@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('line 1\nline 2\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(
  String botHomePath, {
  String? defaultPreferredEffort,
  String? architectPreferredEffort,
  String? implementerPreferredEffort,
  String? reviewerPreferredEffort,
}) {
  Directory(botHomePath).createSync(recursive: true);
  _runJjSync(botHomePath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP3 Bot'],
  );
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.email', 'bot@example.com'],
  );
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync(
    defaultPreferredEffort == null
        ? '# Soul\nRoot Lead.\n'
        : '---\npreferredReasoningEffort: $defaultPreferredEffort\n---\n# Soul\nRoot Lead.\n',
  );
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');

  void writePersona(String id, String? preferredEffort) {
    final dir = Directory(p.join(botHomePath, 'profiles', id))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\nPersona $id\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Role\n$id\n');
    if (preferredEffort != null) {
      File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
        'preferredReasoningEffort: $preferredEffort\n',
      );
    }
  }

  writePersona('architect', architectPreferredEffort);
  writePersona('implementer', implementerPreferredEffort);
  writePersona('reviewer', reviewerPreferredEffort);

  File(p.join(botHomePath, 'src.txt')).writeAsStringSync('base\n');
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

void _safeDeleteDir(Directory dir) {
  if (!dir.existsSync()) {
    return;
  }
  for (var i = 0; i < 6; i++) {
    try {
      dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 60));
    }
  }
}

LlmDoneEvent _done({
  String content = 'ok',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
}) {
  return LlmDoneEvent(
    LlmChatResponse(
      content: content,
      toolCalls: toolCalls,
      usage: const LlmUsageTelemetry(
        promptTokens: 20,
        completionTokens: 8,
        durationMs: 1,
      ),
      finishReason: toolCalls.isEmpty ? 'stop' : 'tool_calls',
    ),
  );
}

class _RecordingLlmDriver implements LlmDriver {
  _RecordingLlmDriver(
    this.providerId,
    this._onChat,
  );

  @override
  final LlmProviderId providerId;

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) _onChat;

  final List<LlmChatRequest> requests = <LlmChatRequest>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    requests.add(request);
    final events = await _onChat(request, cancelToken);
    for (final e in events) {
      yield e;
    }
  }
}

class _StaticContextWindowSource implements ContextWindowSource {
  @override
  Future<ContextWindowSpec> resolve(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  }) async {
    return const ContextWindowSpec(
      contextWindowTokens: 65536,
      source: 'static_test',
    );
  }
}

class _RecordingLlmSyscallHook extends BaseSyscallHook {
  _RecordingLlmSyscallHook(this.recordedArgs);

  final List<Map<String, dynamic>> recordedArgs;

  @override
  String get name => 'recording_llm_hook';

  @override
  Future<HookBeforeResult> beforeSyscall(SyscallHookContext context) async {
    if (context.syscallName == 'sys_llm_chat') {
      recordedArgs.add(Map<String, dynamic>.from(context.args));
    }
    return const HookAllow();
  }
}

ActorSessionManager _createActorManager({
  KernelBootstrapConfig? Function(KernelBootstrapConfig baseConfig)?
      defaultCustomizeConfig,
  KernelBootstrap Function(KernelBootstrapConfig config)? bootstrapFactory,
}) {
  final repoLocks = JjRepositoryLockRegistry();
  final providerQueue = ProviderExecutionQueue();
  final scheduler = BackgroundJobScheduler(
    repoLockRegistry: repoLocks,
    providerQueue: providerQueue,
  );
  return ActorSessionManager(
    repoLockRegistry: repoLocks,
    providerQueue: providerQueue,
    jobScheduler: scheduler,
    defaultCustomizeConfig: defaultCustomizeConfig,
    bootstrapFactory: bootstrapFactory,
  );
}

void main() {
  group('[D-1007] ReasoningEffortResolver precedence & state rules', () {
    test(
      '6-stage precedence, turnOverride non-persistence, default suppression/reset, and labels',
      () {
        final resolver = ReasoningEffortResolver(
          cliExplicitReasoningEffort: 'medium',
          personaPreferredReasoningEffort: 'low',
          daemonDefaultReasoningEffort: 'minimal',
        );

        // Priority 3 (cliExplicit) beats Priority 4 (personaPreferred) & 5 (daemonDefault)
        expect(resolver.sessionSelectedWireValue, equals('default'));
        expect(resolver.defaultOptionLabel, equals('Default (CLI: medium)'));
        final d1 = resolver.resolveDetailed();
        expect(d1.ok, isTrue);
        expect(d1.value!.effort, equals(ReasoningEffort.medium));
        expect(
          d1.value!.layer,
          equals(ReasoningEffortResolutionLayer.cliExplicit),
        );

        // Priority 2 (sessionSelected) beats Priority 3 (cliExplicit)
        final setRes = resolver.setSessionReasoningEffort('xhigh');
        expect(setRes.ok, isTrue);
        expect(setRes.value, equals(ReasoningEffort.xhigh));
        expect(resolver.sessionSelectedWireValue, equals('xhigh'));
        final d2 = resolver.resolveDetailed();
        expect(d2.value!.effort, equals(ReasoningEffort.xhigh));
        expect(
          d2.value!.layer,
          equals(ReasoningEffortResolutionLayer.sessionSelected),
        );

        // Priority 1 (turnOverride) beats Priority 2 without mutating sessionSelected
        final d3 = resolver.resolveDetailed(
          turnOverride: 'max',
          hasTurnOverride: true,
        );
        expect(d3.ok, isTrue);
        expect(d3.value!.effort, equals(ReasoningEffort.max));
        expect(
          d3.value!.layer,
          equals(ReasoningEffortResolutionLayer.turnOverride),
        );
        expect(
          resolver.sessionSelectedReasoningEffort,
          equals(ReasoningEffort.xhigh),
        );

        // turnOverride: "default" suppresses ALL lower layers to null without mutating session
        final d4 = resolver.resolveDetailed(
          turnOverride: 'default',
          hasTurnOverride: true,
        );
        expect(d4.ok, isTrue);
        expect(d4.value!.effort, isNull);
        expect(
          d4.value!.layer,
          equals(ReasoningEffortResolutionLayer.turnOverride),
        );
        expect(
          resolver.sessionSelectedReasoningEffort,
          equals(ReasoningEffort.xhigh),
        );

        // Invalid setSessionReasoningEffort fails closed without mutating session state
        final badSet = resolver.setSessionReasoningEffort('ultra_turbo');
        expect(badSet.ok, isFalse);
        expect(badSet.error!.code, equals(SyscallErrorCode.einval));
        expect(badSet.error!.reason, equals('INVALID_REASONING_EFFORT'));
        expect(
          resolver.sessionSelectedReasoningEffort,
          equals(ReasoningEffort.xhigh),
        );

        // setSessionReasoningEffort('default') clears sessionSelected and falls back to CLI
        final clearRes = resolver.setSessionReasoningEffort('default');
        expect(clearRes.ok, isTrue);
        expect(clearRes.value, isNull);
        expect(resolver.sessionSelectedWireValue, equals('default'));
        final d5 = resolver.resolveDetailed();
        expect(d5.value!.effort, equals(ReasoningEffort.medium));
        expect(
          d5.value!.layer,
          equals(ReasoningEffortResolutionLayer.cliExplicit),
        );

        // Persona-only & daemon-default & unspecified
        final personaOnly = ReasoningEffortResolver(
          personaPreferredReasoningEffort: 'high',
          daemonDefaultReasoningEffort: 'low',
        );
        expect(
          personaOnly.defaultOptionLabel,
          equals('Default (Persona: high)'),
        );
        expect(
          personaOnly.resolveDetailed().value!.layer,
          equals(ReasoningEffortResolutionLayer.personaPreferred),
        );
        personaOnly.updatePersonaReasoningEffort(null);
        expect(personaOnly.defaultOptionLabel, equals('Default (Provider)'));
        expect(
          personaOnly.resolveDetailed().value!.effort,
          equals(ReasoningEffort.low),
        );
        expect(
          personaOnly.resolveDetailed().value!.layer,
          equals(ReasoningEffortResolutionLayer.daemonDefault),
        );

        final empty = ReasoningEffortResolver();
        expect(empty.defaultOptionLabel, equals('Default (Provider)'));
        expect(empty.resolveDetailed().value!.effort, isNull);
        expect(
          empty.resolveDetailed().value!.layer,
          equals(ReasoningEffortResolutionLayer.unspecified),
        );
        expect(empty.effectiveEffortWireValue(), equals('default'));
      },
    );
  });

  group(
    '[D-1007] LeadAgent, KernelBootstrap, ActorSessionManager, ContextInspectionService & RetrospectiveRunner',
    () {
      late Directory tempRoot;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('wp3_effort_d1007_');
      });

      tearDown(() {
        _safeDeleteDir(tempRoot);
      });

      test(
        'LeadAgent omits reasoningEffort when null (B-01), passes wireValue when set, and keeps turnOverride non-persistent',
        () async {
          final repoDir = p.join(tempRoot.path, 'repo_lead');
          _initJjRepo(repoDir);

          final rawSysArgs = <Map<String, dynamic>>[];
          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async => <LlmStreamEvent>[_done(content: 'reply')],
          );
          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: repoDir,
              startupModel: 'local-ollama/gemma4:12b',
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              contextWindowSource: _StaticContextWindowSource(),
              hooks: <SyscallHook>[
                _RecordingLlmSyscallHook(rawSysArgs),
              ],
            ),
          );
          addTearDown(bootstrap.dispose);

          // 1. Unspecified: key must be omitted from sys_llm_chat args & request.reasoningEffort == null
          final r1 =
              await bootstrap.processRunner.submitPrompt(userInput: 'hi 1');
          expect(r1.ok, isTrue);
          expect(r1.reasoningEffort, isNull);
          expect(rawSysArgs.last.containsKey('reasoningEffort'), isFalse);
          expect(driver.requests.last.reasoningEffort, isNull);
          expect(bootstrap.leadAgent.activeTurnReasoningEffort, isNull);

          // 2. Per-turn override: high (non-persistent)
          final r2 = await bootstrap.processRunner.submitPrompt(
            userInput: 'hi 2',
            reasoningEffortOverride: 'high',
            hasReasoningEffortOverride: true,
          );
          expect(r2.ok, isTrue);
          expect(r2.reasoningEffort, equals(ReasoningEffort.high));
          expect(rawSysArgs.last['reasoningEffort'], equals('high'));
          expect(
            driver.requests.last.reasoningEffort,
            equals(ReasoningEffort.high),
          );
          expect(
            bootstrap.reasoningEffortResolver.sessionSelectedReasoningEffort,
            isNull,
          );

          // 3. Subsequent turn without override reverts to null
          final r3 =
              await bootstrap.processRunner.submitPrompt(userInput: 'hi 3');
          expect(r3.ok, isTrue);
          expect(r3.reasoningEffort, isNull);
          expect(rawSysArgs.last.containsKey('reasoningEffort'), isFalse);

          // 4. Invalid turnOverride fails closed with EINVAL
          final r4 = await bootstrap.processRunner.submitPrompt(
            userInput: 'hi 4',
            reasoningEffortOverride: 'invalid_level',
            hasReasoningEffortOverride: true,
          );
          expect(r4.ok, isFalse);
          expect(r4.error!.code, equals(SyscallErrorCode.einval));
          expect(r4.error!.reason, equals('INVALID_REASONING_EFFORT'));
        },
      );

      test(
        'ActorSessionManager _cloneConfigWithHooks preserves startupReasoningEffort; snapshot restores sessionSelected and does NOT revive cliExplicit',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_snap');
          _initBotHome(botHome, defaultPreferredEffort: 'low');

          final driver1 = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async => <LlmStreamEvent>[_done(content: 'turn1')],
          );
          final manager1 = _createActorManager(
            defaultCustomizeConfig: (base) => base.copyWith(
              startupModel: 'local-ollama/gemma4:12b',
              startupReasoningEffort: 'high',
              enableStage2Multiprocess: false,
            ),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              KernelBootstrapConfig(
                workspaceHostRoot: cfg.workspaceHostRoot,
                agentHomeDir: cfg.agentHomeDir,
                personaId: cfg.personaId,
                executionRoots: cfg.executionRoots,
                sessionId: cfg.sessionId,
                sessionUuid: cfg.sessionUuid,
                startupModel: cfg.startupModel,
                startupReasoningEffort: cfg.startupReasoningEffort,
                hooks: cfg.hooks,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver1,
                },
                contextWindowSource: _StaticContextWindowSource(),
              ),
            ),
          );
          addTearDown(manager1.dispose);

          // Fresh open: _cloneConfigWithHooks must preserve startupReasoningEffort ('high')
          final open1 = await manager1.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'chat:main',
          );
          expect(open1.ok, isTrue);
          final sess1 = open1.value!.session;
          expect(
            sess1.bootstrap.reasoningEffortResolver.cliExplicitReasoningEffort,
            equals(ReasoningEffort.high),
          );

          // Set sessionSelected to 'xhigh' and run a prompt to save snapshot
          sess1.bootstrap.processRunner.setSessionReasoningEffort('xhigh');
          final p1 = await manager1.runPrompt(
            sessionId: sess1.sessionId,
            userInput: 'save snapshot',
          );
          expect(p1.ok, isTrue);
          expect(
            driver1.requests.last.reasoningEffort,
            equals(ReasoningEffort.xhigh),
          );
          await manager1.dispose();

          // Restart manager2 WITHOUT startupReasoningEffort:
          // sessionSelected ('xhigh') MUST be restored, cliExplicit ('high') MUST NOT be revived!
          final driver2 = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async => <LlmStreamEvent>[_done(content: 'turn2')],
          );
          final manager2 = _createActorManager(
            defaultCustomizeConfig: (base) => base.copyWith(
              startupModel: 'local-ollama/gemma4:12b',
            ),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              KernelBootstrapConfig(
                workspaceHostRoot: cfg.workspaceHostRoot,
                agentHomeDir: cfg.agentHomeDir,
                personaId: cfg.personaId,
                executionRoots: cfg.executionRoots,
                sessionId: cfg.sessionId,
                sessionUuid: cfg.sessionUuid,
                startupModel: cfg.startupModel,
                startupReasoningEffort: cfg.startupReasoningEffort,
                hooks: cfg.hooks,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver2,
                },
                contextWindowSource: _StaticContextWindowSource(),
              ),
            ),
          );
          addTearDown(manager2.dispose);

          final open2 = await manager2.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'chat:main',
          );
          expect(open2.ok, isTrue);
          final sess2 = open2.value!.session;
          expect(
            sess2.bootstrap.reasoningEffortResolver
                .sessionSelectedReasoningEffort,
            equals(ReasoningEffort.xhigh),
          );
          expect(
            sess2.bootstrap.reasoningEffortResolver.cliExplicitReasoningEffort,
            isNull,
          );

          // Clearing sessionSelected falls back to personaPreferred ('low'), NOT old CLI ('high')
          sess2.bootstrap.processRunner.setSessionReasoningEffort('default');
          final detailAfterClear =
              sess2.bootstrap.reasoningEffortResolver.resolveDetailed();
          expect(detailAfterClear.value!.effort, equals(ReasoningEffort.low));
          expect(
            detailAfterClear.value!.layer,
            equals(ReasoningEffortResolutionLayer.personaPreferred),
          );
        },
      );

      test(
        'ContextInspectionService computes static wire predictions with zero HTTP calls (offline & live)',
        () {
          final botHome = p.join(tempRoot.path, 'bot_home_inspect');
          _initBotHome(botHome, defaultPreferredEffort: 'xhigh');

          // Offline inspect: Gemini 3 Pro shifts xhigh -> high; staticPrediction == true; zero HTTP
          const service = ContextInspectionService();
          final res = service.inspect(
            ContextInspectionRequest(
              cwd: botHome,
              agentHomeDir: botHome,
              personaId: 'default',
              cliExplicitModel: 'gemini/gemini-3-pro-preview',
              environment: const <String, String>{'GEMINI_API_KEY': 'test-key'},
            ),
          );
          expect(res.ok, isTrue);
          final json = res.value!.toJson();
          final effortJson =
              json['reasoningEffortResolution'] as Map<String, dynamic>;
          expect(effortJson['requestedEffort'], equals('xhigh'));
          expect(effortJson['selectedLayer'], equals('persona_preferred'));
          expect(
            effortJson['effectiveModel'],
            equals('gemini/gemini-3-pro-preview'),
          );
          expect(effortJson['predictedEffectiveEffort'], equals('high'));
          expect(
            effortJson['predictedWireField'],
            equals('generationConfig.thinkingConfig.thinkingLevel'),
          );
          expect(effortJson['predictedWireValue'], equals('high'));
          expect(effortJson['shifted'], isTrue);
          expect(effortJson['staticPrediction'], isTrue);

          // Live inspectBootstrap with session selection & override
          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async => <LlmStreamEvent>[_done()],
          );
          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              personaId: 'default',
              startupModel: 'local-ollama/gpt-oss:20b',
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              contextWindowSource: _StaticContextWindowSource(),
            ),
          );
          addTearDown(bootstrap.dispose);

          bootstrap.processRunner.setSessionReasoningEffort('low');
          final liveRes = service.inspectBootstrap(bootstrap);
          expect(liveRes.ok, isTrue);
          final liveEffort = liveRes.value!.reasoningEffortResolution;
          expect(liveEffort['requestedEffort'], equals('low'));
          expect(liveEffort['selectedLayer'], equals('session_selected'));
          expect(liveEffort['predictedWireField'], equals('think'));
          expect(liveEffort['predictedWireValue'], equals('low'));
          expect(liveEffort['shifted'], isFalse);
          expect(liveEffort['staticPrediction'], isTrue);
        },
      );

      test(
        'sys_ask_persona (consultConfigCustomizer) omits startupReasoningEffort and uses consulted persona preferredReasoningEffort',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_consult');
          _initBotHome(
            botHome,
            defaultPreferredEffort: 'low',
            architectPreferredEffort: 'xhigh',
          );

          final recordedEfforts = <ReasoningEffort?>[];
          var callIndex = 0;
          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              recordedEfforts.add(req.reasoningEffort);
              callIndex += 1;
              if (callIndex == 1) {
                return <LlmStreamEvent>[
                  _done(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'c1',
                        name: 'sys_ask_persona',
                        arguments: const <String, dynamic>{
                          'personaId': 'architect',
                          'question': 'Review this design.',
                        },
                      ),
                    ],
                  ),
                ];
              }
              if (callIndex == 2) {
                return <LlmStreamEvent>[_done(content: 'Looks solid.')];
              }
              return <LlmStreamEvent>[_done(content: 'Done consulting.')];
            },
          );

          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              personaId: 'default',
              startupModel: 'local-ollama/gemma4:12b',
              startupReasoningEffort: 'minimal', // CLI explicit on root
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              contextWindowSource: _StaticContextWindowSource(),
            ),
          );
          addTearDown(bootstrap.dispose);

          final res = await bootstrap.processRunner.submitPrompt(
            userInput: 'Ask architect for advice',
          );
          expect(res.ok, isTrue);
          expect(
            recordedEfforts,
            equals(<ReasoningEffort?>[
              ReasoningEffort.minimal,
              ReasoningEffort.xhigh,
              ReasoningEffort.minimal,
            ]),
          );
        },
      );

      test(
        'RetrospectiveRunner uses target persona preferredReasoningEffort without CLI/session leakage',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_retro');
          _initBotHome(botHome, architectPreferredEffort: 'high');

          final repoLocks = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          var step = 0;
          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              step += 1;
              if (step == 1) {
                return <LlmStreamEvent>[
                  _done(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'r1',
                        name: 'sys_skill_noop',
                        arguments: const <String, dynamic>{
                          'reason': 'no changes needed',
                        },
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[_done(content: 'retrospective complete')];
            },
          );

          final runner = RetrospectiveRunner(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
            contextWindowSource: _StaticContextWindowSource(),
            startupModel: 'local-ollama/gemma4:12b',
          );
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: runner,
          );

          final completedJob = await scheduler.triggerReflectNow(
            agentHomeDir: botHome,
            personaId: 'architect',
            originSessionId: 'sess_1',
            wait: true,
          );
          expect(
            completedJob.status,
            equals(BackgroundJobStatus.noop),
            reason: completedJob.result.errorMessage,
          );
          expect(driver.requests, isNotEmpty);
          expect(
            driver.requests.first.reasoningEffort,
            equals(ReasoningEffort.high),
          );
        },
      );
    },
  );

  group(
    '[D-1008] Sub-agent inheritance, sys_spawn override/default/EINVAL, Isolate & GreenTask, ChildRunningSnapshot, Supervisor fallbackModel',
    () {
      late Directory tempRoot;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('wp3_effort_d1008_');
      });

      tearDown(() {
        _safeDeleteDir(tempRoot);
      });

      test(
        'sys_spawn inherits parent turn effort, supports explicit override, "default" clear, and EINVAL (GreenTask)',
        () async {
          final repoDir = p.join(tempRoot.path, 'repo_spawn_green');
          _initJjRepo(repoDir);

          final childEffortsByPrompt = <String, ReasoningEffort?>{};
          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              final allText = req.prompt.messages
                  .map((ProjectedMessage m) => m.content)
                  .join('\n');
              final lastText = req.prompt.messages.isNotEmpty
                  ? req.prompt.messages.last.content
                  : '';
              if (lastText.contains('PARENT_SPAWN_ALL')) {
                return <LlmStreamEvent>[
                  _done(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'sp1',
                        name: 'sys_spawn',
                        arguments: const <String, dynamic>{
                          'profile': 'explorer',
                          'taskPrompt': 'CHILD_INHERIT',
                        },
                      ),
                      LlmToolCallSpec(
                        id: 'sp2',
                        name: 'sys_spawn',
                        arguments: const <String, dynamic>{
                          'profile': 'explorer',
                          'taskPrompt': 'CHILD_OVERRIDE_LOW',
                          'reasoningEffort': 'low',
                        },
                      ),
                      LlmToolCallSpec(
                        id: 'sp3',
                        name: 'sys_spawn',
                        arguments: const <String, dynamic>{
                          'profile': 'explorer',
                          'taskPrompt': 'CHILD_CLEAR_DEFAULT',
                          'reasoningEffort': 'default',
                        },
                      ),
                      LlmToolCallSpec(
                        id: 'sp4',
                        name: 'sys_spawn',
                        arguments: const <String, dynamic>{
                          'profile': 'explorer',
                          'taskPrompt': 'CHILD_INVALID',
                          'reasoningEffort': 'not_a_level',
                        },
                      ),
                    ],
                  ),
                ];
              }
              if (lastText.contains('CHILD_INHERIT')) {
                childEffortsByPrompt['CHILD_INHERIT'] = req.reasoningEffort;
                return <LlmStreamEvent>[_done(content: 'inherit done')];
              }
              if (lastText.contains('CHILD_OVERRIDE_LOW')) {
                childEffortsByPrompt['CHILD_OVERRIDE_LOW'] =
                    req.reasoningEffort;
                return <LlmStreamEvent>[_done(content: 'override done')];
              }
              if (lastText.contains('CHILD_CLEAR_DEFAULT')) {
                childEffortsByPrompt['CHILD_CLEAR_DEFAULT'] =
                    req.reasoningEffort;
                return <LlmStreamEvent>[_done(content: 'clear done')];
              }
              if (allText.contains('INVALID_REASONING_EFFORT') &&
                  !allText.contains('inherit done')) {
                return <LlmStreamEvent>[
                  _done(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'w1',
                        name: 'sys_wait',
                        arguments: const <String, dynamic>{'timeoutMs': 10000},
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[_done(content: 'parent finished')];
            },
          );

          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: repoDir,
              startupModel: 'local-ollama/gemma4:12b',
              startupReasoningEffort: 'high',
              enableStage2Multiprocess: true,
              childWorkerBackend: const GreenTaskChildWorkerBackend(),
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              contextWindowSource: _StaticContextWindowSource(),
            ),
          );
          addTearDown(bootstrap.dispose);

          final toolEvents = <AgentToolCallCompletedEvent>[];
          final sub = bootstrap.processRunner.events.listen((e) {
            if (e is AgentToolCallCompletedEvent) {
              toolEvents.add(e);
            }
          });
          addTearDown(sub.cancel);

          final res = await bootstrap.processRunner.submitPrompt(
            userInput: 'PARENT_SPAWN_ALL',
          );
          expect(res.ok, isTrue);

          final spawnResults =
              toolEvents.where((e) => e.toolName == 'sys_spawn').toList();
          expect(spawnResults.length, equals(4));
          expect(spawnResults[0].ok, isTrue);
          expect(spawnResults[1].ok, isTrue);
          expect(spawnResults[2].ok, isTrue);
          expect(spawnResults[3].ok, isFalse);
          expect(spawnResults[3].errorCode, equals('EINVAL'));

          expect(
            childEffortsByPrompt['CHILD_INHERIT'],
            equals(ReasoningEffort.high),
          );
          expect(
            childEffortsByPrompt['CHILD_OVERRIDE_LOW'],
            equals(ReasoningEffort.low),
          );
          expect(childEffortsByPrompt.containsKey('CHILD_CLEAR_DEFAULT'), isTrue);
          expect(childEffortsByPrompt['CHILD_CLEAR_DEFAULT'], isNull);
        },
      );

      test(
        'Real IsolateChildWorkerBackend propagates reasoningEffort via primitive rawInit (E3-2) and ChildRunningSnapshot exposes it',
        () async {
          final repoDir = p.join(tempRoot.path, 'repo_spawn_isolate');
          _initJjRepo(repoDir);

          final childStarted = Completer<void>();
          final releaseChild = Completer<void>();
          ReasoningEffort? observedChildEffort;

          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              final lastText = req.prompt.messages.isNotEmpty
                  ? req.prompt.messages.last.content
                  : '';
              if (lastText.contains('CHILD_ISOLATE_TASK')) {
                observedChildEffort = req.reasoningEffort;
                if (!childStarted.isCompleted) {
                  childStarted.complete();
                }
                await releaseChild.future;
                return <LlmStreamEvent>[_done(content: 'isolate child ok')];
              }
              return <LlmStreamEvent>[_done(content: 'ok')];
            },
          );

          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: repoDir,
              startupModel: 'local-ollama/gemma4:12b',
              startupReasoningEffort: 'xhigh',
              enableStage2Multiprocess: true,
              childWorkerBackend: const IsolateChildWorkerBackend(),
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              contextWindowSource: _StaticContextWindowSource(),
            ),
          );
          addTearDown(bootstrap.dispose);

          final ctx = SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          );
          final spawnRes = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_spawn',
              args: const <String, dynamic>{
                'profile': 'explorer',
                'taskPrompt': 'CHILD_ISOLATE_TASK',
              },
            ),
          );
          expect(spawnRes.ok, isTrue);
          expect(spawnRes.value!['reasoningEffort'], equals('xhigh'));

          await childStarted.future.timeout(const Duration(seconds: 15));

          final snaps = bootstrap.workerHost!.snapshotProcesses();
          expect(snaps, hasLength(1));
          expect(snaps.first['reasoningEffort'], equals('xhigh'));

          releaseChild.complete();

          final waitRes = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_wait',
              args: const <String, dynamic>{'timeoutMs': 15000},
            ),
          );
          expect(waitRes.ok, isTrue);
          expect(observedChildEffort, equals(ReasoningEffort.xhigh));
        },
      );

      test(
        'Supervisor fallbackModel retry preserves abstract ReasoningEffort (B-02) across attempts',
        () async {
          final repoDir = p.join(tempRoot.path, 'repo_supervisor');
          _initJjRepo(repoDir);

          final observedAttempts = <(String, ReasoningEffort?)>[];
          final openAiDriver = _RecordingLlmDriver(
            LlmProviderId.openai,
            (req, _) async {
              observedAttempts.add((req.model.canonicalId, req.reasoningEffort));
              throw const LlmDriverException(
                SyscallError(
                  code: SyscallErrorCode.eio,
                  reason: 'TRANSIENT_UPSTREAM_ERROR',
                  message: 'Simulated failure on attempt 1',
                  recoverable: true,
                ),
              );
            },
          );
          final geminiDriver = _RecordingLlmDriver(
            LlmProviderId.gemini,
            (req, _) async {
              observedAttempts.add((req.model.canonicalId, req.reasoningEffort));
              return <LlmStreamEvent>[_done(content: 'fallback succeeded')];
            },
          );

          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: repoDir,
              startupModel: 'openai/gpt-5.4',
              startupReasoningEffort: 'xhigh',
              enableStage2Multiprocess: true,
              childWorkerBackend: const GreenTaskChildWorkerBackend(),
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.openai: openAiDriver,
                LlmProviderId.gemini: geminiDriver,
              },
              contextWindowSource: _StaticContextWindowSource(),
            ),
          );
          addTearDown(bootstrap.dispose);

          final ctx = SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          );
          final spawnRes = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_spawn',
              args: const <String, dynamic>{
                'profile': 'explorer',
                'taskPrompt': 'Run supervised check',
                'supervision': <String, dynamic>{
                  'restart': 'on_failure',
                  'maxRetries': 1,
                  'fallbackModel': 'gemini/gemini-3-pro-preview',
                },
              },
            ),
          );
          expect(spawnRes.ok, isTrue);

          final waitRes = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: 'sys_wait',
              args: const <String, dynamic>{'timeoutMs': 15000},
            ),
          );
          expect(waitRes.ok, isTrue);
          expect(observedAttempts, hasLength(2));
          expect(
            observedAttempts[0],
            equals(('openai/gpt-5.4', ReasoningEffort.xhigh)),
          );
          expect(
            observedAttempts[1],
            equals(('gemini/gemini-3-pro-preview', ReasoningEffort.xhigh)),
          );
          final shiftCheck = ReasoningEffortMapper.resolveStatic(
            ModelIdentifier.parse('gemini/gemini-3-pro-preview').value!,
            observedAttempts[1].$2,
          );
          expect(shiftCheck.effectiveEffort, equals(ReasoningEffort.high));
          expect(shiftCheck.shifted, isTrue);
        },
      );
    },
  );

  group(
    '[D-1009] StackedTaskManager, BoardCoordinator, sys_dispatch_card, AgentPrompts',
    () {
      late Directory tempRoot;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('wp3_effort_d1009_');
      });

      tearDown(() {
        _safeDeleteDir(tempRoot);
      });

      test(
        'StackedTaskManager createTask/focusTask validates, updates, clears, and syncs assignedReasoningEffort to BoardCard',
        () async {
          final repoDir = p.join(tempRoot.path, 'repo_stack');
          _initJjRepo(repoDir);

          final jjDriver = JjDriver.forWorkspace(repoDir);
          final manager = StackedTaskManager(jjDriver: jjDriver);
          final coordinator = BoardCoordinator(
            defaultTargetWorkspaceDir: repoDir,
            stackedTaskRegistry: manager.registry,
          );
          manager.attachBoardSyncCallbacks(
            onTaskMutated: (
              taskId, {
              String? actorPersonaId,
              bool isMutatingEdit = false,
            }) =>
                coordinator.syncFromTaskNode(
              taskId,
              actorPersonaId: actorPersonaId,
              isMutatingEdit: isMutatingEdit,
            ),
          );
          addTearDown(manager.dispose);

          // Invalid effort fails closed
          final badCreate = await manager.createTask(
            title: 'Bad task',
            reasoningEffort: 'mega_brain',
          );
          expect(badCreate.ok, isFalse);
          expect(badCreate.error!.code, equals(SyscallErrorCode.einval));
          expect(badCreate.error!.reason, equals('INVALID_REASONING_EFFORT'));

          // Valid create syncs to BoardCard
          final created = await manager.createTask(
            taskId: 'task_effort_1',
            title: 'Effort task',
            reasoningEffort: 'high',
          );
          expect(created.ok, isTrue);
          expect(
            (created.value!['task'] as Map)['assignedReasoningEffort'],
            equals('high'),
          );
          expect(
            coordinator.getCard('task_effort_1')?.assignedReasoningEffort,
            equals(ReasoningEffort.high),
          );

          // focusTask with invalid effort has zero partial mutation on state/model
          final badFocus = await manager.focusTask(
            taskId: 'task_effort_1',
            state: 'running',
            reasoningEffort: 'bogus',
            hasReasoningEffort: true,
          );
          expect(badFocus.ok, isFalse);
          expect(badFocus.error!.reason, equals('INVALID_REASONING_EFFORT'));
          expect(
            manager.registry.getByTaskId('task_effort_1')!.state,
            equals(StackedTaskState.todo),
          );

          // focusTask with 'default' clears assignedReasoningEffort and syncs to BoardCard
          final cleared = await manager.focusTask(
            taskId: 'task_effort_1',
            reasoningEffort: 'default',
            hasReasoningEffort: true,
          );
          expect(cleared.ok, isTrue);
          expect(
            (cleared.value!['task'] as Map)
                .containsKey('assignedReasoningEffort'),
            isFalse,
          );
          expect(
            coordinator.getCard('task_effort_1')?.assignedReasoningEffort,
            isNull,
          );

          final schema = StackedTaskManager.buildToolSchema();
          final props = schema.parametersJsonSchema['properties'] as Map;
          expect(props.containsKey('reasoningEffort'), isTrue);
        },
      );

      test(
        'BoardCoordinator propagates card.assignedReasoningEffort in implement, needs_input suspended resume, non-suspended resume, and review',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_board');
          _initBotHome(
            botHome,
            implementerPreferredEffort: 'low',
            reviewerPreferredEffort: 'minimal',
          );

          final turnEfforts = <(String, ReasoningEffort?)>[];
          var implStep = 0;

          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              final joined = req.prompt.messages
                  .map((ProjectedMessage m) => m.content)
                  .join('\n');
              if (implStep >= 2 &&
                  (joined.contains('Review') || joined.contains('reviewer'))) {
                turnEfforts.add(('review', req.reasoningEffort));
                return <LlmStreamEvent>[_done(content: 'Review approved.')];
              }
              implStep += 1;
              if (implStep == 1) {
                turnEfforts.add(('implement', req.reasoningEffort));
                return <LlmStreamEvent>[
                  _done(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'ask1',
                        name: 'sys_request_input',
                        arguments: const <String, dynamic>{
                          'question': 'Need confirmation?',
                          'contextSummary': 'Confirming before finalizing card.',
                          'options': <String>['Yes', 'No'],
                        },
                      ),
                    ],
                  ),
                ];
              }
              turnEfforts.add(('resume_suspended', req.reasoningEffort));
              return <LlmStreamEvent>[
                _done(content: 'Implementation finished.'),
              ];
            },
          );

          late final BoardCoordinator coordinator;
          final actorManager = _createActorManager(
            defaultCustomizeConfig: (base) => base.copyWith(
              startupModel: 'local-ollama/gemma4:12b',
              enableStructuredStopSyscalls: true,
            ),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              KernelBootstrapConfig(
                workspaceHostRoot: cfg.workspaceHostRoot,
                agentHomeDir: cfg.agentHomeDir,
                personaId: cfg.personaId,
                executionRoots: cfg.executionRoots,
                sessionId: cfg.sessionId,
                sessionUuid: cfg.sessionUuid,
                startupModel: cfg.startupModel,
                startupReasoningEffort: cfg.startupReasoningEffort,
                enableStructuredStopSyscalls: true,
                boardCoordinator: coordinator,
                hooks: cfg.hooks,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
                contextWindowSource: _StaticContextWindowSource(),
              ),
            ),
          );
          coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            actorSessionManager: actorManager,
          );
          addTearDown(() async {
            await coordinator.dispose();
            await actorManager.dispose();
          });

          final createRes = await coordinator.createCard(
            cardId: 'card_eff_1',
            title: 'Effort Propagation Card',
            description:
                'Verify card effort across implement, resume, and review.',
            acceptanceCriteria: 'All turns use xhigh.',
            assigneePersonaId: 'implementer',
            reviewerPersonaId: 'reviewer',
            assignedReasoningEffort: 'xhigh',
            autoStart: true,
          );
          expect(createRes.ok, isTrue);
          expect(
            createRes.value!.assignedReasoningEffort,
            equals(ReasoningEffort.xhigh),
          );

          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          expect(
            coordinator.getCard('card_eff_1')!.state,
            equals(BoardCardState.needsInput),
          );
          expect(turnEfforts, contains(('implement', ReasoningEffort.xhigh)));

          // Answer pending input -> triggers _executeResumeAfterAnswer (session.isSuspended == true branch!)
          final ansRes = await coordinator.answerCardInput(
            cardId: 'card_eff_1',
            answerText: 'Proceed with Yes',
            selectedOption: 'Yes',
          );
          expect(ansRes.ok, isTrue);

          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

          expect(
            turnEfforts,
            equals(<(String, ReasoningEffort?)>[
              ('implement', ReasoningEffort.xhigh),
              ('resume_suspended', ReasoningEffort.xhigh),
              ('review', ReasoningEffort.xhigh),
            ]),
          );

          // Verify the non-suspended branch of _executeResumeAfterAnswer
          final nonSuspEfforts = <ReasoningEffort?>[];
          final driverNonSusp = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async {
              nonSuspEfforts.add(req.reasoningEffort);
              return <LlmStreamEvent>[
                _done(content: 'Resumed without suspension'),
              ];
            },
          );
          late final BoardCoordinator coord2;
          final actorManager2 = _createActorManager(
            defaultCustomizeConfig: (base) => base.copyWith(
              startupModel: 'local-ollama/gemma4:12b',
            ),
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              KernelBootstrapConfig(
                workspaceHostRoot: cfg.workspaceHostRoot,
                agentHomeDir: cfg.agentHomeDir,
                personaId: cfg.personaId,
                executionRoots: cfg.executionRoots,
                sessionId: cfg.sessionId,
                sessionUuid: cfg.sessionUuid,
                startupModel: cfg.startupModel,
                boardCoordinator: coord2,
                hooks: cfg.hooks,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driverNonSusp,
                },
                contextWindowSource: _StaticContextWindowSource(),
              ),
            ),
          );
          coord2 = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            actorSessionManager: actorManager2,
          );
          addTearDown(() async {
            await coord2.dispose();
            await actorManager2.dispose();
          });

          final c2 = await coord2.createCard(
            cardId: 'card_eff_nonsusp',
            title: 'Non-suspended resume',
            assigneePersonaId: 'implementer',
            assignedReasoningEffort: 'max',
            initialState: BoardCardState.inProgress,
          );
          expect(c2.ok, isTrue);
          final toNeeds = await coord2.transitionCard(
            cardId: 'card_eff_nonsusp',
            toState: BoardCardState.needsInput,
            actorType: BoardActorType.system,
            comment: 'Need human input',
            pendingInput: PendingInputPrompt(
              question: 'Guidance?',
              sessionKey: 'implementer::card:card_eff_nonsusp',
              requestedAtUtc: DateTime.now().toUtc().toIso8601String(),
            ),
          );
          expect(toNeeds.ok, isTrue);

          final ans2 = await coord2.answerCardInput(
            cardId: 'card_eff_nonsusp',
            answerText: 'Continue',
          );
          expect(ans2.ok, isTrue);
          await coord2.waitForIdle(timeout: const Duration(seconds: 20));
          expect(nonSuspEfforts, equals(<ReasoningEffort?>[ReasoningEffort.max]));
        },
      );

      test(
        'sys_dispatch_card validates and propagates assignedReasoningEffort; AgentPrompts preserves prefix & sorted tool schemas',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_dispatch');
          _initBotHome(botHome);

          final coordinator = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
          );
          addTearDown(coordinator.dispose);

          final driver = _RecordingLlmDriver(
            LlmProviderId.localOllama,
            (req, _) async => <LlmStreamEvent>[_done()],
          );
          final bootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              personaId: 'default',
              startupModel: 'local-ollama/gemma4:12b',
              enableStage2Multiprocess: true,
              enableStage3Team: true,
              boardCoordinator: coordinator,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
              contextWindowSource: _StaticContextWindowSource(),
            ),
          );
          addTearDown(bootstrap.dispose);

          final ctx = SyscallContext(
            pid: bootstrap.pcb.pid,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          );

          final bad = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: sysDispatchCardName,
              args: const <String, dynamic>{
                'title': 'Bad effort card',
                'description': 'desc',
                'acceptanceCriteria': 'ac',
                'assigneePersonaId': 'implementer',
                'assignedReasoningEffort': 'super_duper',
                'autoStart': false,
              },
            ),
          );
          expect(bad.ok, isFalse);
          expect(bad.error!.code, equals(SyscallErrorCode.einval));
          expect(bad.error!.reason, equals('INVALID_REASONING_EFFORT'));

          final good = await bootstrap.syscallGate.invoke(
            ctx,
            SyscallRequest(
              name: sysDispatchCardName,
              args: const <String, dynamic>{
                'cardId': 'disp_eff_1',
                'title': 'Good effort card',
                'description': 'desc',
                'acceptanceCriteria': 'ac',
                'assigneePersonaId': 'implementer',
                'assignedReasoningEffort': 'medium',
                'autoStart': false,
              },
            ),
          );
          expect(good.ok, isTrue);
          expect(
            coordinator.getCard('disp_eff_1')?.assignedReasoningEffort,
            equals(ReasoningEffort.medium),
          );

          expect(
            AgentPrompts.leadStage2Instruction,
            contains('reasoningEffort'),
          );
          expect(
            AgentPrompts.leadStage3Instruction,
            contains('reasoningEffort'),
          );
          final toolNames = bootstrap.pcb.memory.systemSegment.pinned.tools
              .map((t) => t.name)
              .toList();
          final sortedNames = List<String>.from(toolNames)..sort();
          expect(toolNames, equals(sortedNames));
        },
      );
    },
  );
}
