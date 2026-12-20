import 'dart:convert';

import 'package:agent_observer/agent_observer.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

final class _MinimalCoreHost implements ServiceHostCore {
  _MinimalCoreHost({
    required this.eventBus,
    DateTime Function()? clock,
  }) : _clock = clock ?? (() => DateTime.utc(2026, 12, 20, 12, 0));

  final DateTime Function() _clock;
  bool disposed = false;

  @override
  DateTime Function() get clock => _clock;

  @override
  bool get isDisposed => disposed;

  @override
  String? get activeWorkspaceCwd => null;

  @override
  String? get activeAgentHomeDir => null;

  @override
  final SystemEventPort eventBus;

  @override
  void sendNotification(String method, Map<String, dynamic> params) {}
}

final class _RecordingRpcRegistrar implements ServiceRpcRegistrar {
  final Map<String, ServiceRpcRequestHandler> requests =
      <String, ServiceRpcRequestHandler>{};
  final Map<String, ServiceRpcNotificationHandler> notifications =
      <String, ServiceRpcNotificationHandler>{};

  @override
  void registerRequest(String method, ServiceRpcRequestHandler handler) {
    if (requests.containsKey(method)) {
      throw StateError('Duplicate request method: $method');
    }
    requests[method] = handler;
  }

  @override
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  ) {
    if (notifications.containsKey(method)) {
      throw StateError('Duplicate notification method: $method');
    }
    notifications[method] = handler;
  }
}

void main() {
  group('ObserverSystemService manifest & minimal privilege ([D-2407])', () {
    test('exposes zero LLM commands, zero session contributions, and exact RPC set', () {
      final service = ObserverSystemService();
      final manifest = service.manifest;

      expect(manifest.serviceId, 'observer');
      expect(manifest.version, '1.0.0');
      expect(manifest.displayName, 'Runtime Observer');
      expect(manifest.commands, isEmpty);
      expect(manifest.ownedSessionKeyPrefixes, isEmpty);
      expect(manifest.ownedWorkspacePrefixes, isEmpty);
      expect(manifest.botHomeReadOnlySubpaths, isEmpty);
      expect(manifest.botHomeWritableExceptions, isEmpty);
      expect(manifest.usesServiceMaxStepsForOwnedWorkspaces, isFalse);
      expect(manifest.rpcMethods, ObserverRpcMethods.all);
      expect(manifest.rpcNotifications, isEmpty);

      final jsonRoundTrip = jsonDecode(
        jsonEncode(manifest.toManifestSchemaJson()),
      ) as Map<String, dynamic>;
      expect(jsonRoundTrip['serviceId'], 'observer');
      expect(jsonRoundTrip['commands'], isEmpty);
      expect(
        jsonRoundTrip['rpcMethods'],
        containsAll(<String>[
          '_fm_agent_os/observer/summary',
          '_fm_agent_os/observer/reset',
        ]),
      );

      final contribution = service.contributeToSession(
        const ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: '/tmp/ws',
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        ),
      );
      expect(contribution.extraServiceCapabilities, isEmpty);
      expect(contribution.extraStage3ToolBullets, isEmpty);
      expect(contribution.extraBotHomeReadOnlySubpaths, isEmpty);
      expect(contribution.extraBotHomeWritableExceptionSubpaths, isEmpty);
    });

    test('mounts with ServiceHostCore only and unsubscribes idempotently on dispose', () async {
      final bus = SystemEventBus();
      final core = _MinimalCoreHost(eventBus: bus.scopeFor('observer'));
      final service = ObserverSystemService();
      service.mountWith(core: core);

      bus.publishKernel('kernel.turn.completed', <String, dynamic>{
        'sessionId': 's1',
        'personaId': 'p1',
        'ok': true,
        'steps': 2,
        'toolCallsExecuted': 1,
      });

      final before = service.contributeStatus();
      expect(
        (before['serviceStatus'] as Map<String, dynamic>)['observer']['turnsCompleted'],
        1,
      );

      await service.dispose();
      await service.dispose(); // idempotent
      expect(service.isDisposed, isTrue);

      // Events published after dispose must not be aggregated.
      bus.publishKernel('kernel.turn.completed', <String, dynamic>{
        'sessionId': 's1',
        'personaId': 'p1',
        'ok': true,
        'steps': 3,
        'toolCallsExecuted': 2,
      });

      final after = service.contributeStatus();
      expect(
        (after['serviceStatus'] as Map<String, dynamic>)['observer']['turnsCompleted'],
        1,
      );
    });
  });

  group('ObserverAggregator telemetry & safety ([D-2408])', () {
    test('zero syscallTotal yields invalidArgsRate == 0.0 and null avgCacheHitRate', () {
      final agg = ObserverAggregator();
      final summary = agg.buildSummary();
      final totals = summary['totals'] as Map<String, dynamic>;
      expect(totals['syscallTotal'], 0);
      expect(totals['invalidArgsRate'], 0.0);
      expect(totals['avgCacheHitRate'], isNull);

      final roundTripped = jsonDecode(jsonEncode(summary)) as Map<String, dynamic>;
      expect(roundTripped, equals(summary));
    });

    test('aggregates tokens, KV cache, paging, syscalls, turns, and Ring 1 events', () {
      final bus = SystemEventBus(
        clock: () => DateTime.utc(2026, 12, 20, 12, 30),
      );
      final core = _MinimalCoreHost(eventBus: bus.scopeFor('observer'));
      final service = ObserverSystemService();
      service.mountWith(core: core);

      bus.publishKernel('kernel.llm.io', <String, dynamic>{
        'sessionId': 's1',
        'personaId': 'coder',
        'promptTokens': 100,
        'completionTokens': 50,
        'totalTokens': 150,
        'cachedTokens': 60,
        'cacheWriteTokens': 10,
        'cacheHitRate': 0.6,
        'cacheMissWarning': true,
        'evictedPagesInStep': 2,
        'swappedDirtyPagesInStep': 1,
        'residentCleanPages': 4,
        'evictedCleanPages': 2,
        'stalePagesCount': 1,
      });
      bus.publishKernel('kernel.llm.io', <String, dynamic>{
        'sessionId': 's2',
        'personaId': 'reviewer',
        'promptTokens': 200,
        'completionTokens': 100,
        'cachedTokens': 160,
        'cacheHitRate': 0.8,
        'evictedPagesInStep': 1,
        'swappedDirtyPagesInStep': 3,
      });

      bus.publishKernel('kernel.syscall.audited', <String, dynamic>{
        'sessionId': 's1',
        'personaId': 'coder',
        'serviceId': null,
        'syscallName': 'vfs_read',
        'decision': 'allow',
        'ok': true,
        'durationMs': 12,
      });
      bus.publishKernel('kernel.syscall.audited', <String, dynamic>{
        'sessionId': 's1',
        'personaId': 'coder',
        'serviceId': 'kanban',
        'serviceCommand': 'card_update',
        'syscallName': 'sys_service_call',
        'invokedViaAlias': true,
        'decision': 'allow',
        'ok': false,
        'errorCode': 'INVALID_ARGS',
        'durationMs': 5,
      });
      bus.publishKernel('kernel.syscall.audited', <String, dynamic>{
        'sessionId': 's2',
        'personaId': 'reviewer',
        'serviceId': 'shared_board',
        'serviceCommand': 'board_write',
        'syscallName': 'sys_service_call',
        'decision': 'deny',
        'ok': false,
        'errorCode': 'EACCES',
        'durationMs': 3,
      });

      bus.publishKernel('kernel.turn.completed', <String, dynamic>{
        'sessionId': 's1',
        'personaId': 'coder',
        'ok': true,
        'steps': 3,
        'toolCallsExecuted': 2,
      });

      final kanbanPort = bus.scopeFor('kanban');
      kanbanPort.publish('kanban.card_completed', <String, dynamic>{'cardId': 'c1'});
      kanbanPort.publish('kanban.card_completed', <String, dynamic>{'cardId': 'c2'});

      final boardPort = bus.scopeFor('shared_board');
      boardPort.publish('shared_board.board_updated', <String, dynamic>{'boardId': 'b1'});

      final summary = service.aggregator.buildSummary();
      final totals = summary['totals'] as Map<String, dynamic>;
      expect(totals['llmCalls'], 2);
      expect(totals['promptTokens'], 300);
      expect(totals['completionTokens'], 150);
      expect(totals['totalTokens'], 450);
      expect(totals['cachedTokens'], 220);
      expect(totals['cacheWriteTokens'], 10);
      expect(totals['avgCacheHitRate'], closeTo(0.7, 1e-9));
      expect(totals['cacheMissWarnings'], 1);
      expect(totals['evictedPagesTotal'], 3);
      expect(totals['swappedDirtyPagesTotal'], 4);
      expect(totals['lastResidentCleanPages'], 4);
      expect(totals['lastEvictedCleanPages'], 2);
      expect(totals['lastStalePagesCount'], 1);

      expect(totals['syscallTotal'], 3);
      expect(totals['syscallOk'], 1);
      expect(totals['syscallFailed'], 2);
      expect(totals['invalidArgsCount'], 1);
      expect(totals['deniedCount'], 1);
      expect(totals['legacyAliasCalls'], 1);
      expect(totals['totalDurationMs'], 20);
      expect(totals['invalidArgsRate'], closeTo(1 / 3, 1e-9));

      expect(totals['turnsCompleted'], 1);
      expect(totals['turnsOk'], 1);
      expect(totals['totalSteps'], 3);
      expect(totals['totalToolCallsExecuted'], 2);

      final byService = summary['byService'] as Map<String, dynamic>;
      expect(byService.keys, containsAll(<String>['kernel', 'kanban', 'shared_board']));
      expect((byService['kernel'] as Map<String, dynamic>)['syscallOk'], 1);
      expect((byService['kanban'] as Map<String, dynamic>)['invalidArgsCount'], 1);
      expect((byService['shared_board'] as Map<String, dynamic>)['deniedCount'], 1);

      final kanbanEvents = summary['kanbanEvents'] as Map<String, dynamic>;
      expect(kanbanEvents['kanban.card_completed'], 2);
      final boardEvents = summary['sharedBoardEvents'] as Map<String, dynamic>;
      expect(boardEvents['shared_board.board_updated'], 1);

      final roundTripped = jsonDecode(jsonEncode(summary)) as Map<String, dynamic>;
      expect(roundTripped, equals(summary));
    });

    test('detects consecutive (3) and window-frequency (5) repeated tool warnings', () {
      final agg = ObserverAggregator();
      final ts = DateTime.utc(2026, 12, 20, 12, 0);

      void emitCall(String sessionId, String name, {String? errorCode}) {
        agg.recordEvent(
          SystemEvent(
            topic: 'kernel.syscall.audited',
            sourceServiceId: 'kernel',
            timestamp: ts,
            payload: <String, dynamic>{
              'sessionId': sessionId,
              'personaId': 'p1',
              'syscallName': name,
              'ok': errorCode == null,
              'errorCode': errorCode,
            },
          ),
        );
      }

      // 3 consecutive calls trigger warning.
      emitCall('s-consec', 'vfs_read', errorCode: 'ENOENT');
      emitCall('s-consec', 'vfs_read', errorCode: 'ENOENT');
      expect(agg.buildSummary()['repeatedToolWarnings'], isEmpty);
      emitCall('s-consec', 'vfs_read', errorCode: 'ENOENT');

      final consecWarnings = agg.buildSummary(sessionId: 's-consec')['repeatedToolWarnings'] as List<dynamic>;
      expect(consecWarnings, hasLength(1));
      expect((consecWarnings.first as Map<String, dynamic>)['consecutiveCount'], 3);
      expect((consecWarnings.first as Map<String, dynamic>)['syscallKey'], 'vfs_read');

      // 5 non-consecutive calls in window trigger frequency warning.
      for (var i = 0; i < 4; i++) {
        emitCall('s-freq', 'vfs_grep');
        emitCall('s-freq', 'vfs_list');
      }
      expect(agg.buildSummary(sessionId: 's-freq')['repeatedToolWarnings'], isEmpty);
      emitCall('s-freq', 'vfs_grep');

      final freqWarnings = agg.buildSummary(sessionId: 's-freq')['repeatedToolWarnings'] as List<dynamic>;
      expect(freqWarnings, hasLength(1));
      expect((freqWarnings.first as Map<String, dynamic>)['count'], 5);
      expect((freqWarnings.first as Map<String, dynamic>)['syscallKey'], 'vfs_grep');
    });

    test('evicts oldest sessions and warnings FIFO when bounds are exceeded', () {
      final agg = ObserverAggregator(
        maxSessions: 2,
        maxRepeatedWarnings: 2,
        consecutiveThreshold: 1,
      );
      final ts = DateTime.utc(2026, 12, 20, 12, 0);

      for (var i = 1; i <= 3; i++) {
        agg.recordEvent(
          SystemEvent(
            topic: 'kernel.syscall.audited',
            sourceServiceId: 'kernel',
            timestamp: ts,
            payload: <String, dynamic>{
              'sessionId': 's$i',
              'personaId': 'p1',
              'syscallName': 'vfs_read',
              'ok': true,
            },
          ),
        );
      }

      final summary = agg.buildSummary();
      final bySession = summary['bySession'] as Map<String, dynamic>;
      expect(bySession.keys.toList(), equals(<String>['s2', 's3']));

      final warnings = summary['repeatedToolWarnings'] as List<dynamic>;
      expect(warnings, hasLength(2));
      expect(
        warnings.map((w) => (w as Map<String, dynamic>)['sessionId']).toList(),
        equals(<String>['s2', 's3']),
      );
    });
  });

  group('ObserverRpcHandlers ([D-2409])', () {
    test('registers summary/reset routes with filtering and JSON round-trip', () async {
      final agg = ObserverAggregator();
      final registrar = _RecordingRpcRegistrar();
      final handlers = ObserverRpcHandlers(aggregator: agg);
      handlers.registerRoutes(registrar);

      expect(registrar.requests.keys, containsAll(ObserverRpcMethods.all));

      agg.recordEvent(
        SystemEvent(
          topic: 'kernel.syscall.audited',
          sourceServiceId: 'kernel',
          timestamp: DateTime.utc(2026, 12, 20, 12, 0),
          payload: <String, dynamic>{
            'sessionId': 's1',
            'personaId': 'p1',
            'serviceId': 'kanban',
            'serviceCommand': 'board_get',
            'syscallName': 'sys_service_call',
            'ok': true,
          },
        ),
      );
      agg.recordEvent(
        SystemEvent(
          topic: 'kernel.syscall.audited',
          sourceServiceId: 'kernel',
          timestamp: DateTime.utc(2026, 12, 20, 12, 0),
          payload: <String, dynamic>{
            'sessionId': 's2',
            'personaId': 'p2',
            'syscallName': 'vfs_read',
            'ok': true,
          },
        ),
      );

      final filtered = await registrar.requests[ObserverRpcMethods.summary]!(
        <String, dynamic>{
          'sessionId': 's1',
          'personaId': 'p1',
          'serviceId': 'kanban',
        },
      ) as Map<String, dynamic>;

      final roundTrip = jsonDecode(jsonEncode(filtered)) as Map<String, dynamic>;
      expect((roundTrip['bySession'] as Map<String, dynamic>).keys, <String>['s1']);
      expect((roundTrip['byPersona'] as Map<String, dynamic>).keys, <String>['p1']);
      expect((roundTrip['byService'] as Map<String, dynamic>).keys, <String>['kanban']);

      final resetRes = await registrar.requests[ObserverRpcMethods.reset]!(
        <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect(resetRes, equals(<String, dynamic>{'ok': true}));

      final afterReset = await registrar.requests[ObserverRpcMethods.summary]!(
        <String, dynamic>{},
      ) as Map<String, dynamic>;
      expect((afterReset['totals'] as Map<String, dynamic>)['syscallTotal'], 0);
      expect(afterReset['bySession'], isEmpty);
    });
  });
}
