import 'dart:async';
import 'dart:io';

import 'package:agent_conference/agent_conference.dart';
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

void _initJjRepo(
  String dirPath, {
  String initialFile = 'README.md',
  String initialContent = '# Initial\n',
}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'Conference Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'conf@example.com'],
  );
  final file = File(p.join(dirPath, initialFile));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(initialContent);
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(
  String botHomePath, {
  List<String> subPersonas = const <String>[
    'architect',
    'implementer',
    'reviewer',
  ],
  Map<String, String> preferredModels = const <String, String>{},
}) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nLead bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nLead\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  final defaultModelLine = preferredModels['default'] != null
      ? 'preferred_model: "${preferredModels['default']}"\n'
      : '';
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead Bot"\nicon: "preset:lead"\n$defaultModelLine',
  );

  for (final name in subPersonas) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync('# Memory\n$name\n');
    final modelLine = preferredModels[name] != null
        ? 'preferred_model: "${preferredModels[name]}"\n'
        : '';
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n$modelLine',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._responder);

  final Future<List<LlmStreamEvent>> Function(
    LlmChatRequest request,
    CancellationToken? cancelToken,
  ) _responder;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  int callCount = 0;
  final List<LlmChatRequest> recordedRequests = <LlmChatRequest>[];

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    callCount += 1;
    recordedRequests.add(request);
    final events = await _responder(request, cancelToken);
    for (final event in events) {
      if (cancelToken?.isCancelled ?? false) {
        return;
      }
      yield event;
    }
  }
}

List<LlmStreamEvent> _textEvents(List<String> chunks) {
  final full = chunks.join();
  return <LlmStreamEvent>[
    for (final c in chunks) LlmTextDelta(c),
    LlmDoneEvent(
      LlmChatResponse(
        content: full,
        usage: const LlmUsageTelemetry(
          promptTokens: 20,
          completionTokens: 10,
          durationMs: 5,
        ),
      ),
    ),
  ];
}

void main() {
  group('GroupChatOrchestrator (brainstorm / U-01) & Single-Layer [PASS] Gate ([D-1407], [D-2705])', () {
    late Directory tempRoot;
    late String botHome;
    late ActorSessionManager sessionManager;
    late GroupChatOrchestrator orchestrator;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_conf_brainstorm_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(
        botHome,
        subPersonas: const <String>['architect', 'implementer', 'reviewer'],
      );
      final lockRegistry = JjRepositoryLockRegistry();
      final queue = ProviderExecutionQueue();
      sessionManager = ActorSessionManager(
        providerQueue: queue,
        repoLockRegistry: lockRegistry,
        sessionPolicyResolver: (sessionKey, roots) =>
            sessionKey.contextId.startsWith('card:') ||
                    sessionKey.contextId.startsWith('task:')
                ? const SessionLifecyclePolicy(
                    preserveOnWorkspaceSwitch: true,
                  )
                : SessionLifecyclePolicy.interactiveDefault,
      );
      orchestrator = GroupChatOrchestrator(sessionManager: sessionManager);
    });

    tearDown(() async {
      await orchestrator.dispose();
      await sessionManager.dispose();
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test('pre-validation rejects Mode A and out-of-range maxBotTurns', () async {
      final modeARes = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: null,
        userText: 'Hello team',
      );
      expect(modeARes.ok, isFalse);
      expect(modeARes.error!.reason, 'GROUP_CHAT_REQUIRES_BOT_HOME');

      final lowTurns = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Hello team',
        maxBotTurns: 0,
      );
      expect(lowTurns.ok, isFalse);
      expect(lowTurns.error!.reason, 'INVALID_MAX_BOT_TURNS');

      final highTurns = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: 'Hello team',
        maxBotTurns: 31,
      );
      expect(highTurns.ok, isFalse);
      expect(highTurns.error!.reason, 'INVALID_MAX_BOT_TURNS');
    });

    test('hybrid @mention chain -> round-robin chunked [PASS] suppression (0 chunks, memory rollback) -> substantive interjection -> converged_all_pass', () async {
      var architectTurns = 0;
      var reviewerTurns = 0;
      final emittedStreamChunksByPersona = <String, List<String>>{};

      final driver = _ScriptedLlmDriver((req, _) async {
        final userMsg = req.prompt.messages.last.content;
        if (userMsg.contains('Your personaId: @architect')) {
          architectTurns += 1;
          if (architectTurns == 1) {
            return _textEvents(const <String>[
              'Design proposal: ',
              'use isolated VFS cache.',
            ]);
          }
          return _textEvents(const <String>[
            'Good catch, I will add TTL invalidation.',
          ]);
        }
        if (userMsg.contains('Your personaId: @implementer')) {
          // Streamed chunk-by-chunk [PASS]: must emit 0 downstream chunks and roll back memory.
          return _textEvents(const <String>['[PA', 'SS]']);
        }
        if (userMsg.contains('Your personaId: @reviewer')) {
          reviewerTurns += 1;
          if (reviewerTurns == 1) {
            return _textEvents(const <String>[
              '@architect please address cache invalidation edge cases.',
            ]);
          }
          return _textEvents(const <String>['PASS']);
        }
        // default persona passes during round-robin.
        return _textEvents(const <String>['[PASS]']);
      });

      final events = <GroupChatEvent>[];
      final sub = orchestrator.events.listen(events.add);
      addTearDown(sub.cancel);

      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect please propose caching architecture',
        maxBotTurns: 10,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
          onLlmStreamEvent: (sid, turnIndex, ev) {
            if (ev is LlmTextDelta) {
              final persona = base.personaId ?? 'default';
              emittedStreamChunksByPersona
                  .putIfAbsent(persona, () => <String>[])
                  .add(ev.text);
            }
          },
        ),
      );

      expect(res.ok, isTrue);
      final outcome = res.value!;
      expect(outcome.protocol, ConferenceProtocol.brainstorm);
      expect(outcome.stopReason, 'converged_all_pass');
      // Substantive turns: architect(1) -> reviewer(1) -> architect(2) = 3 turns.
      expect(outcome.botTurnCount, 3);
      expect(outcome.passCount, greaterThanOrEqualTo(3));

      // Implementer only returned [PASS]: 0 chunks emitted, 0 timeline entries, 0 memory turns kept.
      expect(emittedStreamChunksByPersona['implementer'], isNull);
      final implSession = sessionManager.getActiveByKey(
        SessionKey(personaId: 'implementer', contextId: 'chat:group'),
        stateRootDir: botHome,
      );
      expect(implSession, isNotNull);
      expect(implSession!.bootstrap.pcb.memory.historySegment.turns, isEmpty);

      // Timeline contains user message + 3 substantive bot messages, ZERO [PASS] entries.
      final timeline = await ChatTimelineStore(stateRootDir: botHome)
          .loadRecent('chat:group');
      expect(timeline.length, 4);
      expect(
        timeline.any((e) => e.text.toUpperCase().contains('PASS')),
        isFalse,
      );

      // Final speaking_state event must reset to idle and carry protocol='brainstorm'.
      final speakingEvents =
          events.where((e) => e.eventKind == 'speaking_state').toList();
      expect(speakingEvents.last.activity, 'idle');
      expect(speakingEvents.last.personaId, isNull);
      expect(speakingEvents.last.protocol, 'brainstorm');
    });

    test('mutual @mention infinite loop stops strictly at maxBotTurns=1 and maxBotTurns=3 with system_notice', () async {
      final driver = _ScriptedLlmDriver((req, _) async {
        final userMsg = req.prompt.messages.last.content;
        if (userMsg.contains('Your personaId: @architect')) {
          return _textEvents(const <String>['Handing to @implementer']);
        }
        return _textEvents(const <String>['Handing back to @architect']);
      });

      KernelBootstrapConfig customizer(KernelBootstrapConfig base) =>
          base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          );

      final res1 = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect start loop',
        maxBotTurns: 1,
        customizeConfig: customizer,
      );
      expect(res1.ok, isTrue);
      expect(res1.value!.stopReason, 'max_bot_turns_reached');
      expect(res1.value!.botTurnCount, 1);
      expect(
        res1.value!.appendedEntries
            .any((e) => e.kind == ChatTimelineEntryKind.systemNotice),
        isTrue,
      );

      final res3 = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect start loop 3',
        maxBotTurns: 3,
        customizeConfig: customizer,
      );
      expect(res3.ok, isTrue);
      expect(res3.value!.stopReason, 'max_bot_turns_reached');
      expect(res3.value!.botTurnCount, 3);
    });

    test('cancelActiveDiscussion halts an in-flight group round cleanly and emits idle state', () async {
      final started = Completer<void>();
      final gate = Completer<void>();

      final driver = _ScriptedLlmDriver((req, cancelToken) async {
        if (!started.isCompleted) {
          started.complete();
        }
        if (cancelToken != null) {
          await Future.any<void>(<Future<void>>[
            gate.future,
            cancelToken.onCancel,
          ]);
        }
        return _textEvents(const <String>['late response']);
      });

      final future = orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect wait for cancel',
        maxBotTurns: 6,
        customizeConfig: (base) => base.copyWith(
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      await started.future;
      expect(orchestrator.isDiscussionActive(botHome), isTrue);
      expect(orchestrator.isPersonaParticipating(botHome, 'architect'), isTrue);

      // Without interrupt=true, concurrent send must fail closed with ECONFLICT.
      final conflictRes = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect second attempt',
      );
      expect(conflictRes.ok, isFalse);
      expect(conflictRes.error!.code, SyscallErrorCode.econflict);
      expect(conflictRes.error!.reason, 'GROUP_CHAT_ALREADY_ACTIVE');

      expect(orchestrator.cancelActiveDiscussion(botHome), isTrue);

      final res = await future;
      expect(res.ok, isTrue);
      expect(res.value!.stopReason, 'cancelled');
      expect(orchestrator.isDiscussionActive(botHome), isFalse);
    });

    test('automatically injects session.bootstrap.extraGroupChatActionHints when constructor hints are empty ([D-2705])', () async {
      const serviceHint =
          'Use `shared_board_write` via `sys_service_call` to record agreed design notes.';
      final driver = _ScriptedLlmDriver((req, _) async {
        final userMsg = req.prompt.messages.last.content;
        if (userMsg.contains('Your personaId: @architect')) {
          return _textEvents(const <String>['Noted on the shared board.']);
        }
        return _textEvents(const <String>['[PASS]']);
      });

      final res = await orchestrator.sendGroupMessage(
        cwd: botHome,
        agentHomeDir: botHome,
        userText: '@architect record the architecture decision',
        maxBotTurns: 4,
        customizeConfig: (base) => base.copyWith(
          extraGroupChatActionHints: const <String>[serviceHint],
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        ),
      );

      expect(res.ok, isTrue);
      expect(driver.recordedRequests, isNotEmpty);
      final firstUserPrompt =
          driver.recordedRequests.first.prompt.messages.last.content;
      expect(firstUserPrompt, contains(serviceHint));
    });

    test('1on1 GUI model override does not leak into GroupChatOrchestrator turns ([D-2701])', () async {
      final isolatedRoot = Directory.systemTemp.createTempSync('fm_conf_1on1_');
      addTearDown(() {
        if (isolatedRoot.existsSync()) {
          isolatedRoot.deleteSync(recursive: true);
        }
      });
      final modelBotHome = p.join(isolatedRoot.path, 'bot_home');
      _initBotHome(
        modelBotHome,
        subPersonas: const <String>['architect'],
        preferredModels: const <String, String>{
          'default': 'local-ollama/default-model:7b',
          'architect': 'local-ollama/arch-profile:7b',
        },
      );

      final recordedModels = <String>[];
      final driver = _ScriptedLlmDriver((req, _) async {
        recordedModels.add(req.model.canonicalId);
        final userMsg = req.prompt.messages.last.content;
        if (userMsg.contains('Your personaId: @architect')) {
          return _textEvents(const <String>['Architect review complete.']);
        }
        return _textEvents(const <String>['[PASS]']);
      });

      KernelBootstrapConfig customizer(KernelBootstrapConfig base) =>
          base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          );

      // Open a 1on1 direct session for @architect and set a GUI override model.
      final directRes = await sessionManager.openOrRestoreSession(
        cwd: modelBotHome,
        agentHomeDir: modelBotHome,
        personaId: 'architect',
        contextId: 'chat:direct:architect',
        customizeConfig: customizer,
      );
      expect(directRes.ok, isTrue);
      expect(
        directRes.value!.session.bootstrap.modelResolver
            .setSessionModel('local-ollama/gui-override:7b')
            .ok,
        isTrue,
      );

      // Run a group chat turn for @architect; GUI override must NOT leak.
      final groupRes = await orchestrator.sendGroupMessage(
        cwd: modelBotHome,
        agentHomeDir: modelBotHome,
        userText: '@architect please review',
        maxBotTurns: 3,
        customizeConfig: customizer,
      );
      expect(groupRes.ok, isTrue);
      expect(recordedModels, isNotEmpty);
      expect(
        recordedModels.any((m) => m.contains('gui-override')),
        isFalse,
        reason: '1on1 GUI model override must never leak into chat:group',
      );
      expect(recordedModels.first, 'local-ollama/arch-profile:7b');
    });
  });
}
