import 'dart:async';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_auto_approval/agent_auto_approval.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_tool_assist/agent_tool_assist.dart';
import 'package:agent_verification/agent_verification.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

final class _FakeDecisionPort implements RuntimeDecisionEvaluationPort {
  _FakeDecisionPort({
    required this.available,
    required this.onEvaluate,
  });

  bool available;
  RuntimeDecisionPredicateOutcome? Function(RuntimeDecisionPredicateQuery query)
      onEvaluate;

  @override
  bool isAvailableForScope({required String cwd, String? agentHomeDir}) =>
      available;

  @override
  Future<RuntimeDecisionPredicateOutcome?> evaluatePredicateOrNull(
    RuntimeDecisionPredicateQuery query,
  ) async {
    if (!available) {
      return null;
    }
    return onEvaluate(query);
  }
}

final class _FakeApprovalInterceptor implements ApprovalInterceptor {
  _FakeApprovalInterceptor(this.handler);

  final Future<ApprovalDecision?> Function(ApprovalRequest request) handler;
  int callCount = 0;

  @override
  Future<ApprovalDecision?> tryAutoApprove(
    ApprovalRequest request, {
    required String cwd,
    String? agentHomeDir,
    CancellationToken? cancelToken,
  }) {
    callCount += 1;
    return handler(request);
  }
}

final class _RecordingApprovalHandler implements ApprovalHandler {
  _RecordingApprovalHandler({
    this.decision = const ApprovalDecision.rejectOnce(),
  });

  final ApprovalDecision decision;
  final List<ApprovalRequest> recorded = <ApprovalRequest>[];

  @override
  Future<ApprovalDecision> requestApproval(
    ApprovalRequest request, {
    CancellationToken? cancelToken,
  }) async {
    recorded.add(request);
    return decision;
  }
}

ApprovalRequest _sampleRequest({
  String syscallName = 'sys_exec',
  String title = 'Run dart analyze',
  String kind = 'execute',
  Map<String, dynamic> argsSummary = const <String, dynamic>{
    'command': 'dart',
    'args': <String>['analyze'],
  },
}) {
  return ApprovalRequest(
    requestId: 'req_1',
    sessionId: 'sess_1',
    pid: 1,
    syscallName: syscallName,
    title: title,
    kind: kind,
    argsSummary: argsSummary,
  );
}

void main() {
  group('CliPermissionPolicy & InterceptingApprovalHandler [D-4201], [D-4204]',
      () {
    test('parses decision policy and preserves all legacy policy forms', () {
      final decision = CliPermissionPolicy.parse('decision');
      expect(decision.rawSpec, equals('decision'));
      expect(decision.isDecision, isTrue);
      expect(decision.isInteractive, isTrue);

      final interactive = CliPermissionPolicy.parse('interactive');
      expect(interactive.isInteractive, isTrue);
      expect(interactive.isDecision, isFalse);

      final allowOnce = CliPermissionPolicy.parse('allow_once');
      expect(allowOnce.isInteractive, isFalse);
      expect(allowOnce.isDecision, isFalse);
      expect(
        allowOnce.resolveAutomatic(title: 't', kind: 'k', contentText: ''),
        equals('allow_once'),
      );

      final seq = CliPermissionPolicy.parse('reject_once,allow_once');
      expect(
        seq.resolveAutomatic(title: 't', kind: 'k', contentText: ''),
        equals('reject_once'),
      );
      expect(
        seq.resolveAutomatic(title: 't', kind: 'k', contentText: ''),
        equals('allow_once'),
      );

      final rules = CliPermissionPolicy.parse('squash=reject_once,exec=allow_once');
      expect(
        rules.resolveAutomatic(title: 'exec dart', kind: 'execute', contentText: ''),
        equals('allow_once'),
      );
      expect(
        rules.resolveAutomatic(title: 'squash', kind: 'other', contentText: ''),
        equals('reject_once'),
      );

      expect(
        () => CliPermissionPolicy.parse('bogus_policy'),
        throwsA(isA<FormatException>()),
      );
    });

    test('InterceptingApprovalHandler accepts allowOnce, rejects allowAlways, and fails closed on null/throw/cancel',
        () async {
      // 1. allowOnce -> bypasses delegate and notifies onDecision.
      final delegate1 = _RecordingApprovalHandler();
      final interceptor1 = _FakeApprovalInterceptor(
        (_) async => const ApprovalDecision.allowOnce(),
      );
      final observed1 = <ApprovalDecision>[];
      final h1 = InterceptingApprovalHandler(
        delegate: delegate1,
        interceptorProvider: () => interceptor1,
        cwdProvider: () => '/repo',
        onDecision: (_, d) => observed1.add(d),
      );
      final d1 = await h1.requestApproval(_sampleRequest());
      expect(d1.option, equals(ApprovalOption.allowOnce));
      expect(delegate1.recorded, isEmpty);
      expect(observed1, hasLength(1));

      // 2. allowAlways -> defensively ignored and falls back to delegate.
      final delegate2 = _RecordingApprovalHandler(
        decision: const ApprovalDecision.rejectOnce(),
      );
      final interceptor2 = _FakeApprovalInterceptor(
        (_) async => const ApprovalDecision.allowAlways(),
      );
      final h2 = InterceptingApprovalHandler(
        delegate: delegate2,
        interceptorProvider: () => interceptor2,
        cwdProvider: () => '/repo',
      );
      final d2 = await h2.requestApproval(_sampleRequest());
      expect(d2.option, equals(ApprovalOption.rejectOnce));
      expect(delegate2.recorded, hasLength(1));

      // 3. null -> falls back to delegate.
      final delegate3 = _RecordingApprovalHandler(
        decision: const ApprovalDecision.allowOnce(),
      );
      final h3 = InterceptingApprovalHandler(
        delegate: delegate3,
        interceptorProvider: () => _FakeApprovalInterceptor((_) async => null),
        cwdProvider: () => '/repo',
      );
      final d3 = await h3.requestApproval(_sampleRequest());
      expect(d3.option, equals(ApprovalOption.allowOnce));
      expect(delegate3.recorded, hasLength(1));

      // 4. exception -> fails closed to delegate.
      final delegate4 = _RecordingApprovalHandler(
        decision: const ApprovalDecision.rejectOnce(),
      );
      final h4 = InterceptingApprovalHandler(
        delegate: delegate4,
        interceptorProvider: () => _FakeApprovalInterceptor(
          (_) async => throw StateError('boom'),
        ),
        cwdProvider: () => '/repo',
      );
      final d4 = await h4.requestApproval(_sampleRequest());
      expect(d4.option, equals(ApprovalOption.rejectOnce));
      expect(delegate4.recorded, hasLength(1));

      // 5. pre-cancelled token -> returns cancelled without calling interceptor or delegate.
      final delegate5 = _RecordingApprovalHandler();
      final interceptor5 = _FakeApprovalInterceptor(
        (_) async => const ApprovalDecision.allowOnce(),
      );
      final cancel = CancellationTokenSource()..cancel('user cancel');
      final h5 = InterceptingApprovalHandler(
        delegate: delegate5,
        interceptorProvider: () => interceptor5,
        cwdProvider: () => '/repo',
      );
      final d5 = await h5.requestApproval(
        _sampleRequest(),
        cancelToken: cancel.token,
      );
      expect(d5.cancelled, isTrue);
      expect(interceptor5.callCount, equals(0));
      expect(delegate5.recorded, isEmpty);
    });
  });

  group('AcpServer 3-service mount & CLI /permission decision integration [D-4002], [D-4201], [D-4204], [D-4305]',
      () {
    test('mounts tool_assist, auto_approval, verification and drives decision approval end-to-end',
        () async {
      final repo = initTempJjRepo(
        prefix: 'fm_auto_approval_cli_',
        initialFiles: <String, String>{'README.md': '# Demo\n'},
        initialCommit: true,
      );

      final pair = InMemoryAcpStreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: const AcpServerConfig(
          startupModel: 'local-ollama/test-model',
        ),
      );

      final permissionRequests = <Map<String, dynamic>>[];
      final autoApprovalNotifications = <Map<String, dynamic>>[];
      final client = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == AutoApprovalSystemService.kAutoApprovalEventNotification) {
            autoApprovalNotifications.add(Map<String, dynamic>.from(params));
          }
        },
        onRequest: (method, params) async {
          if (method == AcpMethods.sessionRequestPermission) {
            permissionRequests.add(Map<String, dynamic>.from(params));
            return const <String, dynamic>{
              'outcome': <String, dynamic>{
                'outcome': 'selected',
                'optionId': 'reject_once',
              },
            };
          }
          throw JsonRpcException(
            JsonRpcErrorCodes.methodNotFound,
            'Unhandled client request: $method',
          );
        },
      );
      addTearDown(() async {
        await server.dispose();
        await client.close();
        await pair.close();
      });

      // Verify all 3 new services are mounted and interceptor is registered.
      expect(server.findService<ToolAssistSystemService>(), isNotNull);
      expect(server.findService<AutoApprovalSystemService>(), isNotNull);
      expect(server.findService<VerificationSystemService>(), isNotNull);
      expect(server.approvalInterceptor, isNotNull);

      final newRes = await client.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': repo.path,
          'mcpServers': const <Object>[],
        },
      ) as Map<String, dynamic>;
      final sessionId = newRes['sessionId'] as String;

      // Verify _fm_agent_os/status includes all 3 serviceStatus entries.
      final status = await client.sendRequest(
        AcpMethods.status,
        <String, dynamic>{'sessionId': sessionId},
      ) as Map<String, dynamic>;
      final serviceStatus =
          Map<String, dynamic>.from(status['serviceStatus'] as Map);
      expect(serviceStatus.containsKey('tool_assist'), isTrue);
      expect(serviceStatus.containsKey('auto_approval'), isTrue);
      expect(serviceStatus.containsKey('verification'), isTrue);

      // Verify CLI /permission decision fails closed when decision model is unavailable.
      final cliOut = StringBuffer();
      final cliState = CliSessionState(
        cliMode: ResolvedCliMode.single,
        cwd: repo.path,
      )..sessionId = sessionId;
      final renderer = CliSessionRenderer(out: cliOut, useColor: false);
      final permHandler = CliPermissionHandler(
        out: cliOut,
        policy: CliPermissionPolicy.parse('interactive'),
        renderer: renderer,
      );
      final slash = CliSlashCommandHandler(
        out: cliOut,
        peer: client,
        state: cliState,
        renderer: renderer,
        permissionHandler: permHandler,
      );

      final failAction = await slash.tryHandle('/permission decision');
      expect(failAction, isNotNull);
      expect(failAction!.failed, isTrue);
      expect(permHandler.policy.rawSpec, equals('interactive'));
      expect(cliOut.toString(), contains('[Permission Error]'));

      // Inject an available fake decision port returning high-confidence safe.
      var nextProbability = 0.96;
      final fakePort = _FakeDecisionPort(
        available: true,
        onEvaluate: (q) => RuntimeDecisionPredicateOutcome(
          probability: nextProbability,
          confidence: 0.92,
          resolvedModel: 'local-ollama/decision-mock',
          promptTokens: 120,
        ),
      );
      server.setDecisionEvaluationPort(fakePort);

      // Now /permission decision succeeds and switches daemon mode to decision.
      cliOut.clear();
      final okAction = await slash.tryHandle('/permission decision');
      expect(okAction, isNotNull);
      expect(okAction!.failed, isFalse);
      expect(permHandler.policy.isDecision, isTrue);
      expect(
        server.findService<AutoApprovalSystemService>()!.mode,
        equals('decision'),
      );

      // Trigger approval on the materialized session's ApprovalHandler:
      // Case A: high-confidence safe -> auto-approved without sending session/request_permission.
      final managedSession = server.actorManager.getActiveById(sessionId)!;
      final approvalHandler = managedSession.bootstrap.approvalGate.handler;
      expect(approvalHandler, isA<InterceptingApprovalHandler>());

      final highRes = await approvalHandler.requestApproval(
        _sampleRequest(syscallName: 'sys_exec'),
      );
      expect(highRes.option, equals(ApprovalOption.allowOnce));
      expect(permissionRequests, isEmpty);
      // Allow notification flush across in-memory stream.
      await Future<void>.delayed(const Duration(milliseconds: 20));
      expect(autoApprovalNotifications, hasLength(1));

      // Case B: low-confidence -> Fail-Closed falls back to client session/request_permission.
      nextProbability = 0.55;
      final lowRes = await approvalHandler.requestApproval(
        _sampleRequest(syscallName: 'sys_exec'),
      );
      expect(lowRes.option, equals(ApprovalOption.rejectOnce));
      expect(permissionRequests, hasLength(1));

      // Case C: fixed human-only syscall (sys_tx_squash) -> Fail-Closed even with high probability.
      nextProbability = 0.99;
      final squashRes = await approvalHandler.requestApproval(
        _sampleRequest(syscallName: 'sys_tx_squash', title: 'Squash commit'),
      );
      expect(squashRes.option, equals(ApprovalOption.rejectOnce));
      expect(permissionRequests, hasLength(2));

      // Case D: /permission interactive disables daemon decision mode.
      final backAction = await slash.tryHandle('/permission interactive');
      expect(backAction, isNotNull);
      expect(backAction!.failed, isFalse);
      expect(permHandler.policy.rawSpec, equals('interactive'));
      expect(
        server.findService<AutoApprovalSystemService>()!.mode,
        equals('interactive'),
      );
    });
  });
}
