import 'dart:convert';
import 'dart:io';

import 'package:agent_auto_approval/agent_auto_approval.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

void main() {
  group('AutoApprovalSystemService contract & RPC ([D-4201], [D-4204])', () {
    late Directory tempDir;
    late SystemEventBus eventBus;
    late _FakeHost host;
    late _FakeRpcRegistrar registrar;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('auto_approval_svc_test_');
      eventBus = SystemEventBus();
      host = _FakeHost(
        eventBus: eventBus.scopeFor(AutoApprovalSystemService.kServiceId),
        activeWorkspaceCwd: tempDir.path,
      );
      registrar = _FakeRpcRegistrar();
    });

    tearDown(() async {
      await eventBus.dispose();
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('manifest is hidden (0 commands / 0 tok) with 2 RPC methods', () {
      final service = AutoApprovalSystemService();
      final m = service.manifest;
      expect(m.serviceId, equals('auto_approval'));
      expect(m.version, equals('1.0.0'));
      expect(m.commands, isEmpty);
      expect(
        m.rpcMethods,
        equals(<String>{
          AcpMethods.autoApprovalStatus,
          AcpMethods.autoApprovalSetMode,
        }),
      );
      expect(m.rpcNotifications, isEmpty);
      expect(m.ownedSessionKeyPrefixes, isEmpty);
      expect(m.ownedWorkspacePrefixes, isEmpty);

      final contribution = service.contributeToSession(
        ServiceSessionCompilationContext(
          roots: ExecutionRoots(
            targetWorkspaceDir: tempDir.path,
            isTargetDerivedFromAgentHome: false,
          ),
          stage: 3,
          isGroupChatSession: false,
          isConsultSession: false,
        ),
      );
      expect(contribution.extraServiceCapabilities, isEmpty);
      expect(contribution.extraSyscallHooks, isEmpty);
      expect(contribution.extraTxHooks, isEmpty);
      expect(contribution.extraLlmHooks, isEmpty);
      expect(contribution.extraStage3ToolBullets, isEmpty);
    });

    test('E3-3 & E3-6: zero stdout references and zero Ring 1 peer imports',
        () {
      final libDir = Directory('packages/agent_auto_approval/lib');
      expect(libDir.existsSync(), isTrue);

      final dartFiles = libDir
          .listSync(recursive: true)
          .whereType<File>()
          .where((f) => f.path.endsWith('.dart'))
          .toList(growable: false);
      expect(dartFiles, isNotEmpty);

      const forbiddenRing1Packages = <String>[
        'package:agent_decision/',
        'package:agent_kanban/',
        'package:agent_shared_board/',
        'package:agent_observer/',
        'package:agent_growth/',
        'package:agent_conference/',
        'package:agent_mcp_hub/',
        'package:agent_tool_assist/',
        'package:agent_verification/',
      ];
      final stdoutPattern = RegExp(r'\bstdout\b');

      for (final file in dartFiles) {
        final content = file.readAsStringSync();
        expect(
          stdoutPattern.hasMatch(content),
          isFalse,
          reason: 'Direct stdout reference found in ${file.path}',
        );
        for (final forbidden in forbiddenRing1Packages) {
          expect(
            content.contains(forbidden),
            isFalse,
            reason: 'Forbidden Ring 1 import "$forbidden" in ${file.path}',
          );
        }
      }
    });

    test('onMount registers ApprovalInterceptor and RPC routes', () async {
      final service = AutoApprovalSystemService();
      service.mountWith(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );
      service.registerRpcRoutes(registrar);

      expect(identical(host.registeredInterceptor, service), isTrue);
      expect(
        registrar.handlers.keys,
        containsAll(<String>[
          AcpMethods.autoApprovalStatus,
          AcpMethods.autoApprovalSetMode,
        ]),
      );

      final status = await registrar.call(AcpMethods.autoApprovalStatus);
      expect(status['mounted'], isTrue);
      expect(status['mode'], equals('interactive'));
      expect(status['decisionAvailable'], isFalse);
      expect(status['unavailableReason'], equals('DECISION_SERVICE_UNMOUNTED'));
      expect(status['safetyThreshold'], equals(0.90));
      expect(status['timeoutMs'], equals(4000));
      expect(
        status['alwaysRequireHumanSyscalls'],
        equals(<String>['sys_spawn', 'sys_tx_rollback', 'sys_tx_squash']),
      );
    });

    test('status & contributeStatus reflect live models.json changes', () async {
      _writeModelsJson(tempDir.path, <String, dynamic>{
        'decision': <String, dynamic>{
          'enable': true,
          'model': 'local-ollama/gemma4:12b',
        },
        'autoApproval': <String, dynamic>{
          'safetyThreshold': 0.92,
          'timeoutMs': 2500,
          'alwaysRequireHumanSyscalls': <String>['sys_exec'],
        },
      });

      host.setDecisionEvaluationPort(
        _StubDecisionPort(available: true),
      );
      final service = AutoApprovalSystemService();
      service.mountWith(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );
      service.registerRpcRoutes(registrar);

      final status1 = await registrar.call(AcpMethods.autoApprovalStatus);
      expect(status1['decisionAvailable'], isTrue);
      expect(status1['unavailableReason'], isNull);
      expect(status1['decisionModel'], equals('local-ollama/gemma4:12b'));
      expect(status1['safetyThreshold'], equals(0.92));
      expect(status1['timeoutMs'], equals(2500));
      expect(
        status1['alwaysRequireHumanSyscalls'],
        equals(<String>[
          'sys_exec',
          'sys_spawn',
          'sys_tx_rollback',
          'sys_tx_squash',
        ]),
      );

      final contributed = service.contributeStatus();
      final serviceStatus =
          (contributed['serviceStatus'] as Map<String, dynamic>)['auto_approval']
              as Map<String, dynamic>;
      expect(serviceStatus['mounted'], isTrue);
      expect(serviceStatus['mode'], equals('interactive'));
      expect(serviceStatus['decisionAvailable'], isTrue);
      expect(serviceStatus['decisionModel'], equals('local-ollama/gemma4:12b'));

      // Update models.json on disk and verify no stale cache is used.
      _writeModelsJson(tempDir.path, <String, dynamic>{
        'decision': <String, dynamic>{
          'enable': true,
          'model': 'local-ollama/qwen3:8b',
        },
        'autoApproval': <String, dynamic>{
          'safetyThreshold': 0.85,
          'timeoutMs': 3000,
        },
      });

      final status2 = await registrar.call(AcpMethods.autoApprovalStatus);
      expect(status2['decisionModel'], equals('local-ollama/qwen3:8b'));
      expect(status2['safetyThreshold'], equals(0.85));
      expect(status2['timeoutMs'], equals(3000));
    });

    test('set_mode validates modes, enforces decision availability, emits event',
        () async {
      final events = <SystemEvent>[];
      eventBus.subscribe('auto_approval.*', events.add);

      final port = _StubDecisionPort(available: false);
      host.setDecisionEvaluationPort(port);

      final service = AutoApprovalSystemService();
      service.mountWith(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );
      service.registerRpcRoutes(registrar);

      // Unknown mode -> -32602 INVALID_APPROVAL_MODE
      await expectLater(
        () => registrar.call(
          AcpMethods.autoApprovalSetMode,
          <String, dynamic>{'mode': 'yolo'},
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map<String, dynamic>)['reason'],
                'reason',
                'INVALID_APPROVAL_MODE',
              ),
        ),
      );
      expect(service.mode, equals('interactive'));

      // Missing mode -> -32602
      await expectLater(
        () => registrar.call(AcpMethods.autoApprovalSetMode),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );

      // Decision unavailable -> -32000 DECISION_MODEL_UNAVAILABLE, mode unchanged
      await expectLater(
        () => registrar.call(
          AcpMethods.autoApprovalSetMode,
          <String, dynamic>{'mode': 'decision'},
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.serverError)
              .having(
                (e) => (e.data as Map<String, dynamic>)['reason'],
                'reason',
                'DECISION_MODEL_UNAVAILABLE',
              ),
        ),
      );
      expect(service.mode, equals('interactive'));
      expect(events, isEmpty);

      // Enable decision -> set_mode succeeds and publishes mode_changed
      port.available = true;
      final resDecision = await registrar.call(
        AcpMethods.autoApprovalSetMode,
        <String, dynamic>{'mode': 'decision'},
      );
      expect(resDecision['mode'], equals('decision'));
      expect(service.mode, equals('decision'));
      expect(events, hasLength(1));
      expect(events.single.topic, equals('auto_approval.mode_changed'));
      expect(events.single.payload['previousMode'], equals('interactive'));
      expect(events.single.payload['mode'], equals('decision'));

      // Switch to allow_once and back to interactive
      final resAllowOnce = await registrar.call(
        AcpMethods.autoApprovalSetMode,
        <String, dynamic>{'mode': 'allow_once'},
      );
      expect(resAllowOnce['mode'], equals('allow_once'));
      expect(service.mode, equals('allow_once'));
    });

    test('dispose makes tryAutoApprove fail-closed immediately', () async {
      final port = _StubDecisionPort(
        available: true,
        outcome: const RuntimeDecisionPredicateOutcome(
          probability: 0.99,
          confidence: 0.95,
          resolvedModel: 'local-ollama/gemma4:12b',
          promptTokens: 50,
        ),
      );
      host.setDecisionEvaluationPort(port);

      final service = AutoApprovalSystemService(initialMode: 'decision');
      service.mountWith(
        core: host,
        workspace: host,
        runtime: host,
        extensions: host,
      );

      await service.dispose();
      expect(service.isDisposed, isTrue);
      expect(service.isMounted, isFalse);

      final decision = await service.tryAutoApprove(
        ApprovalRequest(
          requestId: 'req_1',
          sessionId: 'sess_1',
          pid: 1,
          syscallName: 'sys_exec',
          title: 'Run dart test',
          kind: 'execute',
          argsSummary: const <String, dynamic>{'command': 'dart test'},
        ),
        cwd: tempDir.path,
      );
      expect(decision, isNull);
      expect(port.evaluateCalls, equals(0));
    });
  });
}

void _writeModelsJson(String rootDir, Map<String, dynamic> data) {
  final dir = Directory('$rootDir/.agent_os');
  dir.createSync(recursive: true);
  File('${dir.path}/models.json').writeAsStringSync(jsonEncode(data));
}

final class _StubDecisionPort implements RuntimeDecisionEvaluationPort {
  _StubDecisionPort({
    required this.available,
    this.outcome,
  });

  bool available;
  RuntimeDecisionPredicateOutcome? outcome;
  int evaluateCalls = 0;

  @override
  bool isAvailableForScope({required String cwd, String? agentHomeDir}) =>
      available;

  @override
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) async {
    evaluateCalls++;
    return outcome;
  }
}

final class _FakeRpcRegistrar implements ServiceRpcRegistrar {
  final Map<String, ServiceRpcRequestHandler> handlers =
      <String, ServiceRpcRequestHandler>{};

  @override
  void registerRequest(String method, ServiceRpcRequestHandler handler) {
    if (handlers.containsKey(method)) {
      throw StateError('Duplicate RPC method: $method');
    }
    handlers[method] = handler;
  }

  @override
  void registerNotification(
    String method,
    ServiceRpcNotificationHandler handler,
  ) {}

  Future<Map<String, dynamic>> call(
    String method, [
    Map<String, dynamic> params = const <String, dynamic>{},
  ]) async {
    final handler = handlers[method];
    if (handler == null) {
      throw StateError('No handler registered for $method');
    }
    final result = await handler(params);
    return result as Map<String, dynamic>;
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
    if (registeredInterceptor != null) {
      throw StateError('ApprovalInterceptor already registered');
    }
    registeredInterceptor = interceptor;
  }

  @override
  String? resolveActiveWorkspaceCwd(Map<String, dynamic> params) =>
      activeWorkspaceCwd;

  @override
  Future<String?> resolveOptionalAgentHomeDir(
    Map<String, dynamic> params,
  ) async =>
      activeAgentHomeDir;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
