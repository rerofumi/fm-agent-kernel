import 'dart:convert';
import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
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
      expect(events[1].payload['personaId'], 'architect');
      expect(events[1].payload['promptTokens'], 100);
      expect(events[1].payload['cachedTokens'], 80);
      expect(events[1].payload['evictedCleanPages'], 2);
      expect(events[1].payload['stalePagesCount'], 1);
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
