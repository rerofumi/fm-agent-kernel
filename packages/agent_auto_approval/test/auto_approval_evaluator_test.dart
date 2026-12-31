import 'dart:async';
import 'dart:io';

import 'package:agent_auto_approval/agent_auto_approval.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

void main() {
  group('AutoApprovalEvaluator & Service Fail-Closed matrix ([D-4203], REQ-08)',
      () {
    late Directory tempDir;
    late SystemEventBus eventBus;
    late _FakeHost host;
    late List<SystemEvent> auditedEvents;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('auto_approval_eval_test_');
      eventBus = SystemEventBus();
      auditedEvents = <SystemEvent>[];
      eventBus.subscribe(
        AutoApprovalSystemService.kEventEvaluatedTopic,
        auditedEvents.add,
      );
      host = _FakeHost(
        eventBus: eventBus.scopeFor(AutoApprovalSystemService.kServiceId),
        activeWorkspaceCwd: tempDir.path,
      );
    });

    tearDown(() async {
      await eventBus.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    ApprovalRequest makeRequest({
      String requestId = 'req_1',
      String sessionId = 'sess_1',
      int pid = 1,
      String syscallName = 'sys_exec',
      String title = 'Run read-only status check',
      String kind = 'execute',
      Map<String, dynamic> argsSummary = const <String, dynamic>{
        'command': 'jj status',
      },
      String? agentReason,
      Map<String, dynamic>? metadata,
    }) {
      return ApprovalRequest(
        requestId: requestId,
        sessionId: sessionId,
        pid: pid,
        syscallName: syscallName,
        title: title,
        kind: kind,
        argsSummary: argsSummary,
        agentReason: agentReason,
        metadata: metadata,
      );
    }

    AutoApprovalSystemService mountService({
      String initialMode = 'decision',
      AutoApprovalStaticConfig? autoApprovalConfig,
      DecisionModelConfig? decisionConfig,
      SecretRedactor? redactor,
      Map<String, String>? processEnvironment,
    }) {
      final service = AutoApprovalSystemService(
        initialMode: initialMode,
        redactor: redactor,
        processEnvironment: processEnvironment,
        staticConfigOverride: ModelsConfig(
          decision: decisionConfig ??
              DecisionModelConfig(
                model: ModelIdentifier.parse('local-ollama/gemma4:12b').value!,
              ),
          autoApproval: autoApprovalConfig ?? AutoApprovalStaticConfig.defaults(),
        ),
      );
      service.mountWith(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );
      return service;
    }

    test('Branch 1: high-confidence safe -> allowOnce (never allowAlways) + audit + ACP notification',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (query) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.95,
          confidence: 0.88,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 120,
        ),
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService();

      final decision = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
      );

      expect(decision, isNotNull);
      expect(decision!.option, equals(ApprovalOption.allowOnce));
      expect(decision.cancelled, isFalse);
      expect(decision.option, isNot(equals(ApprovalOption.allowAlways)));

      expect(port.capturedQueries, hasLength(1));
      expect(
        port.capturedQueries.single.callerTag,
        equals(AutoApprovalEvaluator.kCallerTag),
      );
      expect(
        port.capturedQueries.single.questionId,
        equals(AutoApprovalEvaluator.kQuestionId),
      );

      expect(auditedEvents, hasLength(1));
      expect(auditedEvents.single.payload['decision'], equals('allow_once'));
      expect(
        auditedEvents.single.payload['reason'],
        equals('HIGH_CONFIDENCE_SAFE'),
      );
      expect(auditedEvents.single.payload['probability'], equals(0.95));
      expect(auditedEvents.single.payload['confidence'], equals(0.88));
      expect(
        auditedEvents.single.payload['resolvedModel'],
        equals('local-ollama/gemma4:12b'),
      );
      expect(auditedEvents.single.payload['threshold'], equals(0.90));

      expect(host.notifications, hasLength(1));
      expect(
        host.notifications.single.$1,
        equals(AutoApprovalSystemService.kAutoApprovalEventNotification),
      );
      expect(
        host.notifications.single.$2['label'],
        equals('[AI判定 自動承認]'),
      );
      expect(host.notifications.single.$2['decision'], equals('allow_once'));
    });

    test('Branch 1b: high probability with null confidence -> allowOnce',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.90,
          confidence: null,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 80,
        ),
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService();

      final decision = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
      );
      expect(decision, isNotNull);
      expect(decision!.option, equals(ApprovalOption.allowOnce));
    });

    test('Branch 2: low probability or low confidence -> Fail-Closed null',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.89,
          confidence: 0.95,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 90,
        ),
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService();

      final lowProb = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
      );
      expect(lowProb, isNull);
      expect(auditedEvents, hasLength(1));
      expect(
        auditedEvents.last.payload['decision'],
        equals('fallback_human'),
      );
      expect(
        auditedEvents.last.payload['reason'],
        equals('BELOW_SAFETY_THRESHOLD'),
      );
      expect(host.notifications, isEmpty);

      // High probability but confidence below 0.70 -> Fail-Closed
      port.handler = (_) async => const RuntimeDecisionPredicateOutcome(
            probability: 0.96,
            confidence: 0.69,
            resolvedModel: 'local-ollama/gemma4:12b',
            promptTokens: 90,
          );
      final lowConf = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
      );
      expect(lowConf, isNull);
      expect(auditedEvents, hasLength(2));
      expect(
        auditedEvents.last.payload['reason'],
        equals('BELOW_CONFIDENCE_THRESHOLD'),
      );
      expect(host.notifications, isEmpty);
    });

    test('Branch 3: non-evaluable scope (unknown syscall format / kind=delete) -> Fail-Closed without calling port',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.99,
          confidence: 0.99,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 50,
        ),
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService();

      for (final req in <ApprovalRequest>[
        makeRequest(syscallName: ''),
        makeRequest(syscallName: 'INVALID Syscall!'),
        makeRequest(syscallName: 'sys_rm', kind: 'delete'),
      ]) {
        final res = await service.tryAutoApprove(req, cwd: tempDir.path);
        expect(res, isNull);
      }

      expect(port.capturedQueries, isEmpty);
      expect(auditedEvents, hasLength(3));
      expect(
        auditedEvents.every((e) => e.payload['decision'] == 'fallback_human'),
        isTrue,
      );
    });

    test('Branch 4: fixed baseline exclusions, configured exclusions, and wrapped sys_request_approval -> Fail-Closed',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.99,
          confidence: 0.99,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 50,
        ),
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService(
        autoApprovalConfig: AutoApprovalStaticConfig(
          alwaysRequireHumanSyscalls: const <String>['sys_web_fetch'],
        ),
      );

      final excludedRequests = <ApprovalRequest>[
        makeRequest(syscallName: 'sys_tx_squash'),
        makeRequest(syscallName: 'sys_tx_rollback'),
        makeRequest(syscallName: 'sys_spawn'),
        makeRequest(syscallName: 'sys_web_fetch'),
        makeRequest(
          syscallName: 'sys_request_approval',
          argsSummary: const <String, dynamic>{'syscall': 'sys_tx_squash'},
        ),
      ];

      for (final req in excludedRequests) {
        final res = await service.tryAutoApprove(req, cwd: tempDir.path);
        expect(res, isNull, reason: 'Expected Fail-Closed for ${req.syscallName}');
      }

      expect(port.capturedQueries, isEmpty);
      expect(auditedEvents, hasLength(excludedRequests.length));
      expect(
        auditedEvents.every((e) => e.payload['decision'] == 'fallback_human'),
        isTrue,
      );
    });

    test('Branch 5: decision unmounted or unavailable for scope -> Fail-Closed',
        () async {
      // Unmounted port (null)
      final service = mountService();
      final resUnmounted = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
      );
      expect(resUnmounted, isNull);
      expect(
        auditedEvents.last.payload['reason'],
        equals('DECISION_SERVICE_UNMOUNTED'),
      );

      // Mounted port but unavailable for scope
      final port = _MockDecisionPort(available: false);
      host.setDecisionEvaluationPort(port);
      final resUnavailable = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
      );
      expect(resUnavailable, isNull);
      expect(
        auditedEvents.last.payload['reason'],
        equals('DECISION_MODEL_UNAVAILABLE'),
      );
      expect(port.capturedQueries, isEmpty);
    });

    test('Branch 6: evaluation returns null, throws error, or NaN -> Fail-Closed',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => null,
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService();

      expect(
        await service.tryAutoApprove(makeRequest(), cwd: tempDir.path),
        isNull,
      );
      expect(auditedEvents.last.payload['reason'], equals('EVALUATION_NULL'));

      // Exception from port
      port.handler = (_) async => throw StateError('simulated transport crash');
      expect(
        await service.tryAutoApprove(makeRequest(), cwd: tempDir.path),
        isNull,
      );
      expect(auditedEvents.last.payload['reason'], equals('EVALUATION_ERROR'));

      // Non-finite probability
      port.handler = (_) async => const RuntimeDecisionPredicateOutcome(
            probability: double.nan,
            confidence: 0.9,
            resolvedModel: 'local-ollama/gemma4:12b',
            promptTokens: 10,
          );
      expect(
        await service.tryAutoApprove(makeRequest(), cwd: tempDir.path),
        isNull,
      );
      expect(
        auditedEvents.last.payload['reason'],
        equals('INVALID_DECISION_OUTCOME'),
      );
    });

    test('Branch 7: evaluation timeout -> Fail-Closed null', () async {
      final neverCompletes = Completer<RuntimeDecisionPredicateOutcome?>();
      final port = _MockDecisionPort(
        available: true,
        handler: (_) => neverCompletes.future,
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService(
        autoApprovalConfig: AutoApprovalStaticConfig(timeoutMs: 500),
      );

      final res = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
      );
      expect(res, isNull);
      expect(
        auditedEvents.last.payload['reason'],
        equals('EVALUATION_TIMEOUT'),
      );
    });

    test('Branch 8: pre-cancelled and mid-flight cancelled -> Fail-Closed null',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.99,
          confidence: 0.99,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 10,
        ),
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService();

      // Pre-cancelled
      final preCancelled = CancellationTokenSource()..cancel();
      final resPre = await service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
        cancelToken: preCancelled.token,
      );
      expect(resPre, isNull);
      expect(port.capturedQueries, isEmpty);
      expect(auditedEvents.last.payload['reason'], equals('CANCELLED'));

      // Mid-flight cancellation
      final midFlightCompleter = Completer<RuntimeDecisionPredicateOutcome?>();
      port.handler = (_) => midFlightCompleter.future;
      final midTokenSource = CancellationTokenSource();
      final future = service.tryAutoApprove(
        makeRequest(),
        cwd: tempDir.path,
        cancelToken: midTokenSource.token,
      );
      midTokenSource.cancel();
      final resMid = await future;
      expect(resMid, isNull);
      expect(auditedEvents.last.payload['reason'], equals('CANCELLED'));
    });

    test('Mode != decision bypasses evaluation without calling port or emitting events',
        () async {
      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.99,
          confidence: 0.99,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 10,
        ),
      );
      host.setDecisionEvaluationPort(port);

      final interactiveSvc = mountService(initialMode: 'interactive');
      expect(
        await interactiveSvc.tryAutoApprove(makeRequest(), cwd: tempDir.path),
        isNull,
      );
      expect(port.capturedQueries, isEmpty);
      expect(auditedEvents, isEmpty);
    });

    test('SecretRedactor masks secrets in stateText, audit events, and notifications, and caps argsSummary at 2000 chars',
        () async {
      const secretValue = 'MY_SUPER_SECRET_TOKEN_987654321';
      const bearerToken = 'Bearer sk-or-v1-abcdef1234567890';
      final redactor = SecretRedactor(initialSecrets: <String>[secretValue]);

      final port = _MockDecisionPort(
        available: true,
        handler: (_) async => const RuntimeDecisionPredicateOutcome(
          probability: 0.96,
          confidence: 0.91,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 100,
        ),
      );
      host.setDecisionEvaluationPort(port);
      final service = mountService(redactor: redactor);

      final longPayload = 'x' * 3000;
      final decision = await service.tryAutoApprove(
        makeRequest(
          title: 'Run curl with $secretValue',
          argsSummary: <String, dynamic>{
            'authorization': bearerToken,
            'api_key': secretValue,
            'longData': longPayload,
          },
          agentReason: 'Using $secretValue for check',
        ),
        cwd: tempDir.path,
      );

      expect(decision, isNotNull);
      expect(decision!.option, equals(ApprovalOption.allowOnce));

      final stateText = port.capturedQueries.single.stateText;
      expect(stateText.contains(secretValue), isFalse);
      expect(stateText.contains('sk-or-v1-abcdef1234567890'), isFalse);
      expect(stateText.contains(SecretRedactor.redactedToken), isTrue);
      expect(stateText.contains('...(truncated)'), isTrue);

      final argsLine = stateText
          .split('\n')
          .firstWhere((line) => line.startsWith('argsSummary: '));
      final argsValue = argsLine.substring('argsSummary: '.length);
      expect(
        argsValue.length,
        lessThanOrEqualTo(AutoApprovalEvaluator.maxArgsSummaryChars),
      );

      // Verify audit event and ACP notification do not leak secrets either.
      expect(auditedEvents.single.payload.toString().contains(secretValue),
          isFalse);
      expect(
        host.notifications.single.$2.toString().contains(secretValue),
        isFalse,
      );
    });
  });
}

final class _MockDecisionPort implements RuntimeDecisionEvaluationPort {
  _MockDecisionPort({
    required this.available,
    this.handler,
  });

  bool available;
  Future<RuntimeDecisionPredicateOutcome?> Function(
    RuntimeDecisionPredicateQuery query,
  )? handler;
  final List<RuntimeDecisionPredicateQuery> capturedQueries =
      <RuntimeDecisionPredicateQuery>[];

  @override
  bool isAvailableForScope({required String cwd, String? agentHomeDir}) =>
      available;

  @override
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) {
    capturedQueries.add(query);
    final fn = handler;
    if (fn == null) {
      return Future<RuntimeDecisionPredicateOutcome?>.value(null);
    }
    return fn(query);
  }
}

final class _FakeHost
    implements
        ServiceHostCore,
        ServiceHostWorkspace,
        ServiceHostRuntime,
        ServiceHostExtensions {
  _FakeHost({
    required this.eventBus,
    this.activeWorkspaceCwd,
  });

  @override
  final SystemEventPort eventBus;

  @override
  final String? activeWorkspaceCwd;

  @override
  String? get activeAgentHomeDir => null;

  final List<(String, Map<String, dynamic>)> notifications =
      <(String, Map<String, dynamic>)>[];

  RuntimeDecisionEvaluationPort? _decisionPort;
  ApprovalInterceptor? registeredInterceptor;

  @override
  DateTime Function() get clock => DateTime.now;

  @override
  bool get isDisposed => false;

  @override
  void sendNotification(String method, Map<String, dynamic> params) {
    notifications.add((method, params));
  }

  @override
  RuntimeDecisionEvaluationPort? get decisionEvaluationPort => _decisionPort;

  @override
  void setDecisionEvaluationPort(RuntimeDecisionEvaluationPort? port) {
    _decisionPort = port;
  }

  @override
  void registerApprovalInterceptor(ApprovalInterceptor interceptor) {
    registeredInterceptor = interceptor;
  }

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) =>
      activeWorkspaceCwd;

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async =>
      null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
