import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('EventBusAuditLogSink ([D-2403])', () {
    test('writes to delegate before emitting kernel.syscall.audited and kernel.llm.io', () async {
      final timeline = <String>[];
      final delegate = _RecordingAuditLogSink(
        onAppend: (fileName) => timeline.add('persist:$fileName'),
      );
      final bus = SystemEventBus();
      final events = <SystemEvent>[];
      bus.subscribe('kernel.*', (event) {
        timeline.add('emit:${event.topic}');
        events.add(event);
      });

      final sink = EventBusAuditLogSink(
        delegate: delegate,
        eventBus: bus,
        defaultPersonaId: 'architect',
      );
      final logger = AuditLogger(
        workspaceHostRoot: '/tmp/ws',
        sessionId: 'sess-1',
        sink: sink,
      );

      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 1,
          timestamp: DateTime.utc(2026, 12, 20, 12, 0, 0),
          sessionId: 'sess-1',
          pid: 1,
          ring: ProtectionRing.ring1,
          syscallName: 'sys_service_call',
          argsSummary: const <String, dynamic>{'cmd': 'list'},
          approvalRequired: false,
          decision: AuditDecision.allowed,
          ok: true,
          truncated: false,
          durationMs: 12,
          serviceId: 'kanban',
          serviceCommand: 'list',
        ),
      );
      await logger.logLlmIo(
        LlmIoAuditRecord(
          seq: 2,
          turnIndex: 1,
          timestamp: DateTime.utc(2026, 12, 20, 12, 0, 1),
          sessionId: 'sess-1',
          provider: 'ollama',
          model: 'qwen3:8b',
          ok: true,
          promptTokens: 100,
          completionTokens: 25,
          totalTokens: 125,
          cachedTokens: 80,
          cacheHitRate: 0.8,
          durationMs: 400,
          toolCallsCount: 1,
          effectiveWindowTokens: 32768,
          evictedPagesInStep: 1,
          residentCleanPages: 4,
          evictedCleanPages: 2,
          stalePagesCount: 1,
          swappedDirtyPagesInStep: 0,
          swappedDirtyPagesTotal: 0,
          swappedTurnGroupsInStep: 0,
        ),
      );
      await logger.flush();

      expect(
        timeline,
        <String>[
          'persist:${AuditLogger.syscallsFileName}',
          'emit:kernel.syscall.audited',
          'persist:${AuditLogger.llmIoFileName}',
          'emit:kernel.llm.io',
        ],
      );
      expect(events, hasLength(2));
      expect(events[0].sourceServiceId, 'kernel');
      expect(events[0].payload['personaId'], 'architect');
      expect(events[0].payload['syscallName'], 'sys_service_call');
      expect(events[0].payload['serviceId'], 'kanban');
      expect(events[0].payload['decision'], 'ALLOWED');
      expect(events[0].payload.containsKey('hookInterventions'), isFalse);
      expect(events[1].payload['personaId'], 'architect');
      expect(events[1].payload['promptTokens'], 100);
      expect(events[1].payload['cachedTokens'], 80);
      expect(events[1].payload['evictedCleanPages'], 2);
      expect(events[1].payload['stalePagesCount'], 1);
      expect(events[1].payload.containsKey('hookInterventions'), isFalse);
    });

    test('forwards non-empty hookInterventions for syscall and llm_io events with redaction and omits when empty ([D-2911])', () async {
      final secret = 'sk-hook-secret-abcdef1234567890';
      final redactor = SecretRedactor(initialSecrets: <String>[secret]);
      final bus = SystemEventBus();
      final events = <SystemEvent>[];
      bus.subscribe('kernel.*', events.add);

      final sink = EventBusAuditLogSink(
        delegate: _RecordingAuditLogSink(),
        eventBus: bus,
        defaultPersonaId: 'coder',
      );
      final logger = AuditLogger(
        workspaceHostRoot: '/tmp/ws',
        sessionId: 'sess-hook-int',
        redactor: redactor,
        sink: sink,
      );

      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 1,
          timestamp: DateTime.utc(2026, 12, 26, 12, 0, 0),
          sessionId: 'sess-hook-int',
          pid: 1,
          ring: ProtectionRing.ring2,
          syscallName: 'sys_exec',
          argsSummary: const <String, dynamic>{'cmd': 'dart test'},
          approvalRequired: false,
          decision: AuditDecision.allowed,
          ok: false,
          errorCode: 'EXIT_1',
          truncated: false,
          hookInterventions: <HookInterventionRecord>[
            HookInterventionRecord(
              hookName: 'tool_assist_hook',
              serviceId: 'mock_tool_assist',
              hookPoint: 'transformAfterSyscall',
              action: 'enrich_error',
              reason: 'hint for $secret',
            ),
          ],
        ),
      );
      await logger.logLlmIo(
        LlmIoAuditRecord(
          seq: 2,
          turnIndex: 1,
          timestamp: DateTime.utc(2026, 12, 26, 12, 0, 1),
          sessionId: 'sess-hook-int',
          provider: 'ollama',
          model: 'qwen3:8b',
          ok: true,
          promptTokens: 50,
          completionTokens: 10,
          totalTokens: 60,
          durationMs: 120,
          toolCallsCount: 0,
          hookInterventions: const <HookInterventionRecord>[
            HookInterventionRecord(
              hookName: 'governor_hook',
              serviceId: 'mock_governor',
              hookPoint: 'beforeLlmRequest',
              action: 'append_tail_note',
              reason: 'SOFT_CAP_WARNING',
            ),
          ],
        ),
      );
      // Empty hookInterventions list must omit the key.
      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 3,
          timestamp: DateTime.utc(2026, 12, 26, 12, 0, 2),
          sessionId: 'sess-hook-int',
          pid: 1,
          ring: ProtectionRing.ring2,
          syscallName: 'sys_read',
          argsSummary: const <String, dynamic>{},
          approvalRequired: false,
          decision: AuditDecision.allowed,
          ok: true,
          truncated: false,
          hookInterventions: const <HookInterventionRecord>[],
        ),
      );
      await logger.flush();

      expect(events, hasLength(3));

      final syscallPayload = events[0].payload;
      expect(events[0].topic, 'kernel.syscall.audited');
      expect(syscallPayload['hookInterventions'], isA<List<dynamic>>());
      final syscallInterventions =
          syscallPayload['hookInterventions'] as List<dynamic>;
      expect(syscallInterventions, hasLength(1));
      final syscallFirst = syscallInterventions.single as Map<String, dynamic>;
      expect(syscallFirst['hookName'], 'tool_assist_hook');
      expect(syscallFirst['serviceId'], 'mock_tool_assist');
      expect(syscallFirst['hookPoint'], 'transformAfterSyscall');
      expect(syscallFirst['action'], 'enrich_error');
      expect(jsonEncode(syscallPayload), isNot(contains(secret)));

      final llmPayload = events[1].payload;
      expect(events[1].topic, 'kernel.llm.io');
      expect(llmPayload['hookInterventions'], isA<List<dynamic>>());
      final llmInterventions = llmPayload['hookInterventions'] as List<dynamic>;
      expect(llmInterventions, hasLength(1));
      final llmFirst = llmInterventions.single as Map<String, dynamic>;
      expect(llmFirst['hookName'], 'governor_hook');
      expect(llmFirst['serviceId'], 'mock_governor');
      expect(llmFirst['hookPoint'], 'beforeLlmRequest');
      expect(llmFirst['action'], 'append_tail_note');
      expect(llmFirst['reason'], 'SOFT_CAP_WARNING');

      expect(events[2].topic, 'kernel.syscall.audited');
      expect(events[2].payload.containsKey('hookInterventions'), isFalse);
    });

    test('propagates delegate failure without emitting any event', () async {
      final bus = SystemEventBus();
      final events = <SystemEvent>[];
      bus.subscribe('kernel.*', events.add);

      final sink = EventBusAuditLogSink(
        delegate: _RecordingAuditLogSink(throwOnAppend: true),
        eventBus: bus,
      );

      await expectLater(
        () => sink.appendRecord(
          sessionId: 'sess-err',
          fileName: AuditLogger.syscallsFileName,
          encodedJsonLine: jsonEncode(<String, dynamic>{'sessionId': 'sess-err'}),
        ),
        throwsA(isA<StateError>()),
      );
      expect(events, isEmpty);
    });

    test('subscriber exception does not fail appendRecord', () async {
      final delegate = _RecordingAuditLogSink();
      final errors = <String>[];
      final bus = SystemEventBus(onSubscriberError: errors.add);
      bus.subscribe('kernel.*', (_) => throw StateError('subscriber boom'));

      final sink = EventBusAuditLogSink(
        delegate: delegate,
        eventBus: bus,
      );

      await sink.appendRecord(
        sessionId: 'sess-ok',
        fileName: AuditLogger.syscallsFileName,
        encodedJsonLine: jsonEncode(<String, dynamic>{
          'sessionId': 'sess-ok',
          'syscallName': 'sys_read',
          'ok': true,
        }),
      );

      expect(delegate.records, hasLength(1));
      expect(errors, hasLength(1));
    });

    test('redacts secrets before emitting via AuditLogger', () async {
      final secret = 'sk-test-secret-1234567890abcdef';
      final redactor = SecretRedactor(initialSecrets: <String>[secret]);
      final bus = SystemEventBus();
      final events = <SystemEvent>[];
      bus.subscribe('kernel.syscall.audited', events.add);

      final sink = EventBusAuditLogSink(
        delegate: _RecordingAuditLogSink(),
        eventBus: bus,
      );
      final logger = AuditLogger(
        workspaceHostRoot: '/tmp/ws',
        sessionId: 'sess-secret',
        redactor: redactor,
        sink: sink,
      );

      await logger.logSyscall(
        SyscallAuditRecord(
          seq: 1,
          timestamp: DateTime.utc(2026, 12, 20, 12, 0, 0),
          sessionId: 'sess-secret',
          pid: 1,
          ring: ProtectionRing.ring0,
          syscallName: 'sys_exec',
          argsSummary: <String, dynamic>{'token': secret},
          approvalRequired: false,
          decision: AuditDecision.deniedByPolicy,
          ok: false,
          errorCode: 'EACCES',
          errorReason: 'failed with $secret',
          truncated: false,
        ),
      );

      expect(events, hasLength(1));
      expect(jsonEncode(events.single.toJson()), isNot(contains(secret)));
    });

    test('ignores unknown fileNames for event emission while persisting', () async {
      final delegate = _RecordingAuditLogSink();
      final bus = SystemEventBus();
      final events = <SystemEvent>[];
      bus.subscribe('*', events.add);

      final sink = EventBusAuditLogSink(
        delegate: delegate,
        eventBus: bus,
      );

      await sink.appendRecord(
        sessionId: 'sess-1',
        fileName: 'other.jsonl',
        encodedJsonLine: jsonEncode(<String, dynamic>{'hello': 'world'}),
      );

      expect(delegate.records, hasLength(1));
      expect(events, isEmpty);
    });
  });

  group('KernelBootstrapConfig & onTurnCompleted ([D-2404])', () {
    test('copyWith and deriveChildSession propagate eventBus', () {
      final bus = SystemEventBus();
      final base = KernelBootstrapConfig(
        workspaceHostRoot: '/tmp/ws',
        eventBus: bus,
      );

      expect(base.copyWith().eventBus, same(bus));
      expect(base.copyWith(clearEventBus: true).eventBus, isNull);
      for (final kind in DerivedSessionKind.values) {
        final derived = base.deriveChildSession(kind: kind);
        expect(derived.eventBus, same(bus), reason: 'kind=$kind');
      }
    });

    test('LeadAgent.onTurnCompleted publishes kernel.turn.completed event', () async {
      final tempDir = Directory.systemTemp.createTempSync('eventbus_turn_test_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final bus = SystemEventBus();
      final turnEvents = <SystemEvent>[];
      bus.subscribe('kernel.turn.completed', turnEvents.add);

      final bootstrap = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: tempDir.path,
          sessionId: 'sess-turn-1',
          startupModel: 'local-ollama/qwen3:8b',
          eventBus: bus,
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: _StaticLlmDriver('ok response'),
          },
        ),
      );
      addTearDown(bootstrap.dispose);

      final result = await bootstrap.leadAgent.runTurn(userInput: 'hello');
      expect(result.ok, isTrue, reason: 'error=${result.error}');
      expect(turnEvents, hasLength(1));

      final payload = turnEvents.single.payload;
      expect(turnEvents.single.sourceServiceId, 'kernel');
      expect(payload['sessionId'], 'sess-turn-1');
      expect(payload['personaId'], 'mode_a');
      expect(payload['turnIndex'], 1);
      expect(payload['ok'], isTrue);
      expect(payload['model'], 'local-ollama/qwen3:8b');
      expect(payload['steps'], 1);
      expect(payload['toolCallsExecuted'], 0);
      expect(payload['stopReason'], StopReason.endTurn.wireName);
      expect(payload['suppressedPass'], isFalse);
      expect(payload['errorCode'], isNull);
    });
  });

  group('ActorSessionManager kernel.* publishers & JSON round-trips ([D-2504], [D-2506])', () {
    test('ActivatedSkillRecord and TrajectoryFrictionEvent round-trip via JSON', () {
      const skill = ActivatedSkillRecord(
        name: 'dart-tdd',
        version: 2,
        sha256: 'abc123',
        maturity: SkillMaturity.tentative,
        scope: SkillScope.persona,
        activatedAtUtc: '2026-12-21T00:00:00.000Z',
      );
      final skillDecoded = ActivatedSkillRecord.fromJson(skill.toJson());
      expect(skillDecoded.name, 'dart-tdd');
      expect(skillDecoded.version, 2);
      expect(skillDecoded.sha256, 'abc123');
      expect(skillDecoded.maturity, SkillMaturity.tentative);
      expect(skillDecoded.scope, SkillScope.persona);
      expect(skillDecoded.activatedAtUtc, '2026-12-21T00:00:00.000Z');

      const friction = TrajectoryFrictionEvent(
        kind: 'exec_nonzero',
        syscallName: 'sys_exec',
        errorCode: 'EXIT_1',
        errorReason: 'TEST_FAIL',
        argsSummary: 'cmd=dart test',
        detail: '1 test failed',
      );
      final frictionDecoded = TrajectoryFrictionEvent.fromJson(friction.toJson());
      expect(frictionDecoded.kind, 'exec_nonzero');
      expect(frictionDecoded.syscallName, 'sys_exec');
      expect(frictionDecoded.errorCode, 'EXIT_1');
      expect(frictionDecoded.errorReason, 'TEST_FAIL');
      expect(frictionDecoded.argsSummary, 'cmd=dart test');
      expect(frictionDecoded.detail, '1 test failed');
    });

    test('emits kernel.session.prompt_started, kernel.session.turn_settled, kernel.session.evicted and drains tracked tasks', () async {
      final tempDir = Directory.systemTemp.createTempSync('eventbus_session_pub_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final bus = SystemEventBus();
      final engine = BackgroundJobEngine();
      final port = engine.scopeFor('observer_mock');
      addTearDown(engine.dispose);
      addTearDown(bus.dispose);

      final events = <SystemEvent>[];
      var trackedReactionFinished = false;
      bus.subscribe('kernel.*', (event) {
        events.add(event);
        if (event.topic == 'kernel.session.turn_settled') {
          port.trackTask(
            Future<void>.delayed(const Duration(milliseconds: 20))
                .then((_) => trackedReactionFinished = true),
          );
        }
      });

      final manager = ActorSessionManager(
        providerQueue: ProviderExecutionQueue(),
        repoLockRegistry: JjRepositoryLockRegistry(),
        eventBus: bus,
        backgroundJobEngine: engine,
        defaultCustomizeConfig: (base) => base.copyWith(
          eventBus: bus,
          startupModel: 'local-ollama/qwen3:8b',
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: _StaticLlmDriver('settled answer'),
          },
        ),
      );
      addTearDown(manager.dispose);

      final openRes = await manager.openOrRestoreSession(
        cwd: tempDir.path,
        contextId: 'chat:test',
      );
      expect(openRes.ok, isTrue, reason: '${openRes.error}');
      final session = openRes.value!.session;

      final turnRes = await manager.runPrompt(
        sessionId: session.sessionId,
        userInput: 'run check',
      );
      expect(turnRes.ok, isTrue, reason: '${turnRes.error}');
      // runPrompt awaits backgroundJobEngine.drainTrackedTasks() before returning.
      expect(trackedReactionFinished, isTrue);

      final topicsAfterTurn = events.map((e) => e.topic).toList();
      expect(topicsAfterTurn, contains('kernel.session.prompt_started'));
      expect(topicsAfterTurn, contains('kernel.turn.completed'));
      expect(topicsAfterTurn, contains('kernel.session.turn_settled'));

      final promptStarted = events.firstWhere((e) => e.topic == 'kernel.session.prompt_started');
      expect(promptStarted.payload['sessionId'], session.sessionId);
      expect(promptStarted.payload['contextId'], 'chat:test');

      final turnSettled = events.firstWhere((e) => e.topic == 'kernel.session.turn_settled');
      expect(turnSettled.payload['sessionId'], session.sessionId);
      expect(turnSettled.payload['contextId'], 'chat:test');
      expect(turnSettled.payload['userInput'], 'run check');
      expect(turnSettled.payload['finalResponse'], 'settled answer');
      expect(turnSettled.payload['succeeded'], isTrue);
      expect(turnSettled.payload['suspended'], isFalse);
      expect(turnSettled.payload['activatedSkills'], isA<List<dynamic>>());
      expect(turnSettled.payload['frictionEvents'], isA<List<dynamic>>());
      expect(turnSettled.payload['editedFiles'], isA<List<dynamic>>());
      expect(turnSettled.payload['jjDiffStat'], isA<String>());

      // Reset triggers kernel.session.evicted.
      final resetRes = await manager.resetChatSessionBySessionId(
        sessionId: session.sessionId,
        stateRootDir: tempDir.path,
      );
      expect(resetRes.ok, isTrue);
      final evicted = events.firstWhere((e) => e.topic == 'kernel.session.evicted');
      expect(evicted.payload['sessionId'], session.sessionId);
      expect(evicted.payload['reason'], 'chat_reset');
    });

    test('emits kernel.bot_home.attached after opening a Bot Home session', () async {
      final tempDir = Directory.systemTemp.createTempSync('eventbus_bothome_pub_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final botHome = p.join(tempDir.path, 'bot_home');
      Directory(botHome).createSync(recursive: true);
      final initRes = Process.runSync(
        'jj',
        const <String>['--no-pager', 'git', 'init', '--colocate', '.'],
        workingDirectory: botHome,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
      expect(initRes.exitCode, 0, reason: '${initRes.stderr}');
      File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul\n');
      File(p.join(botHome, 'AGENTS.md')).writeAsStringSync('# Agents\n');
      File(p.join(botHome, 'MEMORY.md')).writeAsStringSync('# Memory\n');

      final bus = SystemEventBus();
      final engine = BackgroundJobEngine();
      addTearDown(engine.dispose);
      addTearDown(bus.dispose);

      final attachedEvents = <SystemEvent>[];
      bus.subscribe('kernel.bot_home.attached', attachedEvents.add);

      final manager = ActorSessionManager(
        providerQueue: ProviderExecutionQueue(),
        repoLockRegistry: JjRepositoryLockRegistry(),
        eventBus: bus,
        backgroundJobEngine: engine,
      );
      addTearDown(manager.dispose);

      final openRes = await manager.openOrRestoreSession(
        cwd: botHome,
        agentHomeDir: botHome,
        contextId: 'chat:bot',
      );
      expect(openRes.ok, isTrue, reason: '${openRes.error}');
      expect(attachedEvents, hasLength(1));
      expect(
        p.normalize(attachedEvents.single.payload['agentHomeDir'] as String),
        p.normalize(p.absolute(botHome)),
      );
    });
  });
}

final class _RecordingAuditLogSink implements AuditLogSink {
  _RecordingAuditLogSink({
    this.onAppend,
    this.throwOnAppend = false,
  });

  final void Function(String fileName)? onAppend;
  final bool throwOnAppend;
  final List<InMemoryAuditRecord> records = <InMemoryAuditRecord>[];

  @override
  Future<void> appendRecord({
    required String sessionId,
    required String fileName,
    required String encodedJsonLine,
  }) async {
    if (throwOnAppend) {
      throw StateError('disk full');
    }
    onAppend?.call(fileName);
    records.add(
      InMemoryAuditRecord(
        sessionId: sessionId,
        fileName: fileName,
        encodedJsonLine: encodedJsonLine,
      ),
    );
  }

  @override
  Future<void> flush() async {}
}

final class _StaticLlmDriver implements LlmDriver {
  _StaticLlmDriver(this.text);

  final String text;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    yield LlmTextDelta(text);
    yield LlmDoneEvent(
      LlmChatResponse(
        content: text,
        usage: const LlmUsageTelemetry(
          promptTokens: 10,
          completionTokens: 5,
          totalTokens: 15,
          durationMs: 12,
        ),
        finishReason: 'stop',
      ),
    );
  }
}
