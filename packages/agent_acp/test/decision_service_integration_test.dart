import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_conference/agent_conference.dart';
import 'package:agent_decision/agent_decision.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Deterministic mock HTTP server speaking Ollama `/v1/systemone`.
final class _MockSystemOneHttpServer {
  _MockSystemOneHttpServer._(this._server, this._handler);

  final HttpServer _server;
  final Map<String, dynamic> Function(Map<String, dynamic> reqBody) _handler;
  final List<Map<String, dynamic>> requests = <Map<String, dynamic>>[];

  String get baseUrl => 'http://127.0.0.1:${_server.port}';

  static Future<_MockSystemOneHttpServer> start(
    Map<String, dynamic> Function(Map<String, dynamic> reqBody) handler,
  ) async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final wrapper = _MockSystemOneHttpServer._(server, handler);
    server.listen((HttpRequest req) async {
      final rawBody = await utf8.decoder.bind(req).join();
      final decoded = rawBody.trim().isEmpty
          ? <String, dynamic>{}
          : Map<String, dynamic>.from(jsonDecode(rawBody) as Map);
      wrapper.requests.add(decoded);
      final respMap = wrapper._handler(decoded);
      req.response
        ..statusCode = HttpStatus.ok
        ..headers.contentType = ContentType.json
        ..write(jsonEncode(respMap));
      await req.response.close();
    });
    return wrapper;
  }

  Future<void> close() => _server.close(force: true);
}

final class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._responder);

  final List<LlmStreamEvent> Function(LlmChatRequest req) _responder;
  final List<LlmChatRequest> requests = <LlmChatRequest>[];

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    requests.add(request);
    for (final event in _responder(request)) {
      yield event;
    }
  }
}

final class _RecordingRetroExecutor implements RetrospectiveJobExecutor {
  final List<BackgroundJobRecord> jobs = <BackgroundJobRecord>[];

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    jobs.add(job);
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.noop,
      action: 'noop',
      noopReason: 'test_noop',
      workspaceCleanedUp: true,
    );
  }
}

Future<({
  AcpServer server,
  JsonRpcPeer client,
  String sessionId,
})> _startAcpWithSession({
  required String cwd,
  String? botHomePath,
  required AcpServerConfig config,
}) async {
  final pair = InMemoryAcpStreamPair();
  final server = AcpServer(
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    config: config,
  );
  final client = JsonRpcPeer(
    input: pair.clientIn,
    output: pair.clientOut,
    onRequest: (method, params) async {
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

  await client.sendRequest(AcpMethods.initialize, const <String, dynamic>{
    'protocolVersion': 1,
  });

  final newRes = await client.sendRequest(
    AcpMethods.sessionNew,
    <String, dynamic>{
      'cwd': cwd,
      'mcpServers': const <Object>[],
      if (botHomePath != null)
        '_meta': <String, dynamic>{
          AcpMetaKeys.agentHomeDir: botHomePath,
          AcpMetaKeys.personaId: 'default',
          AcpMetaKeys.contextId: 'chat:direct:default',
        },
    },
  ) as Map<String, dynamic>;

  return (
    server: server,
    client: client,
    sessionId: newRes['sessionId'] as String,
  );
}

Future<SyscallResult<Map<String, dynamic>>> _invokeOnSession(
  AcpServer server,
  String sessionId,
  String syscallName, [
  Map<String, dynamic> args = const <String, dynamic>{},
]) {
  final managed = server.requireActiveSession(
    <String, dynamic>{'sessionId': sessionId},
  );
  final bootstrap = managed.bootstrap;
  return bootstrap.syscallGate.invoke(
    SyscallContext(
      pid: bootstrap.pcb.pid,
      capHandle: bootstrap.capHandle,
      sessionId: sessionId,
    ),
    SyscallRequest(name: syscallName, args: args),
  );
}

void main() {
  group('DecisionSystemService ACP integration [REQ-03, REQ-05, REQ-06, REQ-09]', () {
    test('unconfigured decision mounts with 68 RPCs, 0 Segment 0 tokens, hidden from sys_service_list, and EPERM on direct call', () async {
      final repo = initTempJjRepo(
        prefix: 'fm_dec_unconf_',
        initialFiles: const <String, String>{
          'README.md': '# Hello Decision\n',
        },
        initialCommit: true,
      );

      final started = await _startAcpWithSession(
        cwd: repo.path,
        config: const AcpServerConfig(
          startupModel: 'local-ollama/test-model',
        ),
      );

      expect(started.server.findService<DecisionSystemService>(), isNotNull);
      expect(started.server.decisionEvaluationPort, isNotNull);
      expect(
        started.server.rpcRouter.registeredRequestMethods.length,
        equals(68),
      );
      expect(SyscallCatalog.coreEntries.length, equals(43));
      expect(kAcpSyscallCatalog.length, equals(42));

      // _fm_agent_os/status reports 0 Segment 0 tokens for unconfigured decision.
      final status = await started.client.sendRequest(
        AcpMethods.status,
        <String, dynamic>{'sessionId': started.sessionId},
      ) as Map<String, dynamic>;
      final mounted = (status['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final decReport = mounted.singleWhere((e) => e['id'] == 'decision');
      expect(decReport['estimatedToolSchemaTokens'], equals(0));
      expect(decReport['estimatedServiceIndexTokens'], equals(0));
      expect(decReport['estimatedSegment0Tokens'], equals(0));
      expect(decReport['grantedScopes'], isEmpty);

      final svcStatus = (status['serviceStatus'] as Map<String, dynamic>)['decision']
          as Map<String, dynamic>;
      expect(svcStatus['configured'], isFalse);
      expect(svcStatus['available'], isFalse);

      // _fm_agent_os/decision/status succeeds with 0 HTTP calls.
      final decStatus = await started.client.sendRequest(
        AcpMethods.decisionStatus,
        <String, dynamic>{'sessionId': started.sessionId, 'cwd': repo.path},
      ) as Map<String, dynamic>;
      expect(decStatus['serviceId'], equals('decision'));
      expect(decStatus['configured'], isFalse);
      expect(decStatus['available'], isFalse);
      expect((decStatus['stats'] as Map<String, dynamic>)['totalHttpRequests'], equals(0));

      // sys_service_list hides decision when unconfigured.
      final listRes = await _invokeOnSession(
        started.server,
        started.sessionId,
        'sys_service_list',
      );
      expect(listRes.ok, isTrue);
      final listedIds = (listRes.value!['services'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map((e) => e['id'] as String)
          .toList();
      expect(listedIds, isNot(contains('decision')));

      // Direct sys_service_call to decision is blocked by Ring 0 capability gate.
      final callRes = await _invokeOnSession(
        started.server,
        started.sessionId,
        'sys_service_call',
        const <String, dynamic>{
          'service': 'decision',
          'command': 'evaluate',
          'args': <String, dynamic>{
            'target': <String, dynamic>{
              'kind': 'vfs_file',
              'path': '/workspace/README.md',
            },
            'questions': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'q1',
                'type': 'predicate',
                'instructions': 'Is this a README?',
              },
            ],
          },
        },
      );
      expect(callRes.ok, isFalse);
      expect(callRes.error?.code, equals(SyscallErrorCode.eperm));
      expect(callRes.error?.reason, equals('CAPABILITY_DENIED'));
    });

    test('configured decision supports evaluate & rank over AcpServer, preserves prompt anchor, emits decision.evaluated, and updates stats', () async {
      final mockServer = await _MockSystemOneHttpServer.start((body) {
        final questions = Map<String, dynamic>.from(body['questions'] as Map);
        final answers = <String, dynamic>{};
        var idx = 0;
        for (final qid in questions.keys) {
          // Deterministic distinct probabilities for ranking verification.
          answers[qid] = <String, dynamic>{
            'probability': idx == 0 ? 0.92 : 0.31,
            'confidence': 0.88,
          };
          idx += 1;
        }
        return <String, dynamic>{
          'answers': answers,
          'usage': <String, dynamic>{
            'prompt_tokens': 120,
            'completion_tokens': 0,
            'total_tokens': 120,
          },
        };
      });
      addTearDown(mockServer.close);

      final repo = initTempJjRepo(
        prefix: 'fm_dec_conf_',
        initialFiles: <String, String>{
          'a_high.txt': 'Architecture specification with secret_marker_never_echo.\n',
          'b_low.txt': 'Unrelated scratch notes.\n',
          '.agent_os/models.json': jsonEncode(<String, dynamic>{
            'decision': <String, dynamic>{
              'model': 'local-ollama/d3:4b',
              'baseUrl': mockServer.baseUrl,
            },
          }),
        },
        initialCommit: true,
      );

      final bus = SystemEventBus();
      addTearDown(bus.dispose);
      final decisionEvents = <SystemEvent>[];
      final sub = bus.subscribe('decision.*', decisionEvents.add);
      addTearDown(sub.cancel);

      final started = await _startAcpWithSession(
        cwd: repo.path,
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          eventBus: bus,
        ),
      );

      // Zero HTTP calls during session creation / status inspection.
      expect(mockServer.requests, isEmpty);

      final status = await started.client.sendRequest(
        AcpMethods.status,
        <String, dynamic>{'sessionId': started.sessionId},
      ) as Map<String, dynamic>;
      final mounted = (status['mountedServices'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final decReport = mounted.singleWhere((e) => e['id'] == 'decision');
      expect(decReport['estimatedToolSchemaTokens'], equals(0));
      expect(decReport['estimatedServiceIndexTokens'], greaterThan(0));
      expect(decReport['grantedScopes'], equals(<String>['svc:decision']));

      // sys_service_list + sys_service_describe expose evaluate and rank.
      final listRes = await _invokeOnSession(
        started.server,
        started.sessionId,
        'sys_service_list',
      );
      expect(listRes.ok, isTrue);
      final listedIds = (listRes.value!['services'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map((e) => e['id'] as String)
          .toList();
      expect(listedIds, contains('decision'));

      final descRes = await _invokeOnSession(
        started.server,
        started.sessionId,
        'sys_service_describe',
        const <String, dynamic>{'service': 'decision'},
      );
      expect(descRes.ok, isTrue);
      final cmdNames = (descRes.value!['commands'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map((e) => e['name'] as String)
          .toList();
      expect(cmdNames, containsAll(<String>['evaluate', 'rank']));

      // Record prompt token anchor before evaluate/rank.
      final managed = started.server.requireActiveSession(
        <String, dynamic>{'sessionId': started.sessionId},
      );
      final anchorBefore = managed.bootstrap.pcb.memory.lastActualPromptTokens;

      // evaluate over VFS file.
      final evalRes = await _invokeOnSession(
        started.server,
        started.sessionId,
        'sys_service_call',
        const <String, dynamic>{
          'service': 'decision',
          'command': 'evaluate',
          'args': <String, dynamic>{
            'target': <String, dynamic>{
              'kind': 'vfs_file',
              'path': '/workspace/a_high.txt',
            },
            'questions': <Map<String, dynamic>>[
              <String, dynamic>{
                'id': 'is_arch',
                'type': 'predicate',
                'instructions': 'Does this describe architecture?',
              },
            ],
          },
        },
      );
      expect(evalRes.ok, isTrue, reason: '${evalRes.error}');
      final evalJsonStr = jsonEncode(evalRes.value);
      expect(evalJsonStr, isNot(contains('secret_marker_never_echo')));
      final answers = evalRes.value!['answers'] as Map<String, dynamic>;
      expect((answers['is_arch'] as Map<String, dynamic>)['probability'], closeTo(0.92, 1e-6));

      // rank over two VFS files.
      final rankRes = await _invokeOnSession(
        started.server,
        started.sessionId,
        'sys_service_call',
        const <String, dynamic>{
          'service': 'decision',
          'command': 'rank',
          'args': <String, dynamic>{
            'candidates': <String, dynamic>{
              'kind': 'vfs_files',
              'paths': <String>[
                '/workspace/a_high.txt',
                '/workspace/b_low.txt',
              ],
            },
            'criterion': <String, dynamic>{
              'type': 'predicate',
              'instructions': 'Relevant to architecture?',
            },
            'topK': 2,
          },
        },
      );
      expect(rankRes.ok, isTrue, reason: '${rankRes.error}');
      final ranked = (rankRes.value!['results'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(ranked, hasLength(2));
      expect(ranked.first['path'], equals('/workspace/a_high.txt'));
      expect(jsonEncode(rankRes.value), isNot(contains('secret_marker_never_echo')));

      // Main conversation prompt token anchor MUST remain untouched ([D-3009]).
      expect(
        managed.bootstrap.pcb.memory.lastActualPromptTokens,
        equals(anchorBefore),
      );

      // EventBus received decision.evaluated events for both calls.
      expect(
        decisionEvents.where((e) => e.topic == 'decision.evaluated').length,
        equals(2),
      );

      // _fm_agent_os/decision/status reflects accurate stats with zero secret leakage.
      final decStatus = await started.client.sendRequest(
        AcpMethods.decisionStatus,
        <String, dynamic>{'sessionId': started.sessionId, 'cwd': repo.path},
      ) as Map<String, dynamic>;
      expect(decStatus['configured'], isTrue);
      expect(decStatus['available'], isTrue);
      expect(decStatus['model'], equals('local-ollama/d3:4b'));
      final stats = decStatus['stats'] as Map<String, dynamic>;
      expect(stats['evaluateCalls'], equals(1));
      expect(stats['rankCalls'], equals(1));
      expect(stats['totalHttpRequests'], equals(2));
      expect(stats['totalPromptTokens'], equals(240));
    });

    test('unmounted decision (--disable-service decision / --profile core) returns -32601 and keeps internal port null with 0 HTTP even when models.json has decision', () async {
      final mockServer = await _MockSystemOneHttpServer.start((_) {
        fail('Decision HTTP endpoint must never be called when service is unmounted');
      });
      addTearDown(mockServer.close);

      final botHome = initTempJjRepo(
        prefix: 'fm_dec_unmounted_',
        initialFiles: <String, String>{
          'SOUL.md': '# Bot\n',
          'profiles/architect/SOUL.md': '# Architect\n',
          'profiles/architect/manifest.json':
              '{"displayName":"Architect","description":"Architecture"}\n',
          '.agent_os/models.json': jsonEncode(<String, dynamic>{
            'decision': <String, dynamic>{
              'model': 'local-ollama/d3:4b',
              'baseUrl': mockServer.baseUrl,
            },
          }),
        },
        initialCommit: true,
      );

      for (final cliArgs in const <List<String>>[
        <String>['--profile', 'full', '--disable-service', 'decision'],
        <String>['--profile', 'core'],
      ]) {
        final resolved = ServiceProfileResolver.resolveFromArgs(cliArgs);
        final driver = _ScriptedLlmDriver((req) {
          final last = req.prompt.messages.last.content;
          if (last.contains('[PASS]')) {
            return <LlmStreamEvent>[
              const LlmTextDelta('[PASS]'),
              makeLlmDoneEvent(content: '[PASS]'),
            ];
          }
          return <LlmStreamEvent>[
            const LlmTextDelta('Reply without decision'),
            makeLlmDoneEvent(content: 'Reply without decision'),
          ];
        });

        final started = await _startAcpWithSession(
          cwd: botHome.path,
          botHomePath: botHome.path,
          config: AcpServerConfig(
            startupModel: 'local-ollama/test-model',
            defaultAgentHomeDir: botHome.path,
            enableKanban: resolved.enabledServiceIds.contains('kanban'),
            enabledServiceIds: resolved.enabledServiceIdSet,
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
                contextWindowSource: const FixedContextWindowSource(),
              ),
            ),
          ),
        );

        expect(started.server.findService<DecisionSystemService>(), isNull);
        expect(started.server.decisionEvaluationPort, isNull);

        await expectLater(
          started.client.sendRequest(
            AcpMethods.decisionStatus,
            <String, dynamic>{'cwd': botHome.path, 'agentHomeDir': botHome.path},
          ),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              JsonRpcErrorCodes.methodNotFound,
            ),
          ),
        );

        // If conference is mounted (--disable-service decision), running brainstorm
        // must still issue 0 HTTP calls to the decision mock server.
        if (started.server.findService<ConferenceSystemService>() != null) {
          final bsRes = await started.client.sendRequest(
            AcpMethods.groupChatSend,
            <String, dynamic>{
              'agentHomeDir': botHome.path,
              'cwd': botHome.path,
              'message': 'Brainstorm with decision unmounted',
              'maxBotTurns': 2,
            },
          ) as Map<String, dynamic>;
          expect(bsRes['ok'], isTrue);
        }

        expect(mockServer.requests, isEmpty);
      }
    });

    test('internal RuntimeDecisionEvaluationPort wires Conference brainstorm gate and Growth retrospective triage independent of mount order, and clears on dispose', () async {
      // Return low probability (0.05 < 0.35) so Conference round-robin candidates
      // lightweight-[PASS] without LLM calls and Growth auto-retrospective skips.
      final mockServer = await _MockSystemOneHttpServer.start((body) {
        final questions = Map<String, dynamic>.from(body['questions'] as Map);
        return <String, dynamic>{
          'answers': <String, dynamic>{
            for (final qid in questions.keys)
              qid: const <String, dynamic>{
                'probability': 0.05,
                'confidence': 0.9,
              },
          },
          'usage': const <String, dynamic>{
            'prompt_tokens': 50,
            'completion_tokens': 0,
            'total_tokens': 50,
          },
        };
      });
      addTearDown(mockServer.close);

      final botHome = initTempJjRepo(
        prefix: 'fm_dec_port_wire_',
        initialFiles: <String, String>{
          'SOUL.md': '# Default Lead\n',
          'profiles/architect/SOUL.md': '# Architect\n',
          'profiles/architect/manifest.json':
              '{"displayName":"Architect","description":"Architecture specialist"}\n',
          'profiles/reviewer/SOUL.md': '# Reviewer\n',
          'profiles/reviewer/manifest.json':
              '{"displayName":"Reviewer","description":"Security reviewer"}\n',
          '.agent_os/models.json': jsonEncode(<String, dynamic>{
            'decision': <String, dynamic>{
              'model': 'local-ollama/d3:4b',
              'baseUrl': mockServer.baseUrl,
            },
          }),
        },
        initialCommit: true,
      );

      final llm = _ScriptedLlmDriver((req) {
        return <LlmStreamEvent>[
          const LlmTextDelta('Initial brainstorm answer'),
          makeLlmDoneEvent(content: 'Initial brainstorm answer'),
        ];
      });
      final retro = _RecordingRetroExecutor();

      final started = await _startAcpWithSession(
        cwd: botHome.path,
        botHomePath: botHome.path,
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          retrospectiveExecutor: retro,
          retrospectiveIdleDelay: const Duration(milliseconds: 30),
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            cfg.copyWith(
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: llm,
              },
              contextWindowSource: const FixedContextWindowSource(),
            ),
          ),
        ),
      );

      // Verify growth & conference were mounted BEFORE decision, yet dynamic
      // port provider resolves the mounted DecisionSystemService port.
      final mountOrder = started.server.mountedServices.map((s) => s.serviceId).toList();
      expect(mountOrder.indexOf('growth'), lessThan(mountOrder.indexOf('decision')));
      expect(mountOrder.indexOf('conference'), lessThan(mountOrder.indexOf('decision')));
      expect(started.server.decisionEvaluationPort, isNotNull);

      // 1. Conference brainstorm round-robin intent gate: only initial default
      // responder calls generative LLM (1 call); architect & reviewer lightweight-PASS
      // via Decision gate (0 generative LLM calls for them).
      final bsRes = await started.client.sendRequest(
        AcpMethods.groupChatSend,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
          'message': 'Quick brainstorm check',
          'maxBotTurns': 4,
        },
      ) as Map<String, dynamic>;
      expect(bsRes['ok'], isTrue);
      expect(bsRes['botTurnsExecuted'], equals(1));
      expect(bsRes['passCount'], greaterThanOrEqualTo(2));
      expect(llm.requests.length, equals(1));
      expect(mockServer.requests.length, greaterThanOrEqualTo(2));

      // 2. Growth automatic retrospective triage: substantive routine turn is
      // skipped by Decision triage, whereas explicit manual reflect bypasses triage.
      final growthSvc = started.server.findService<GrowthSystemService>()!;
      final coordinator = growthSvc.coordinator!;
      await coordinator.onTurnCompleted(
        agentHomeDir: botHome.path,
        personaId: 'default',
        sessionId: started.sessionId,
        turnIndex: 1,
        userInput: 'Update routine comment',
        finalResponse: 'Updated comment.',
        succeeded: true,
        suspended: false,
        toolCallsExecuted: 2,
        mutatingOrExecCount: 1,
        editedFiles: const <String>['/workspace/README.md'],
      );
      await Future<void>.delayed(const Duration(milliseconds: 150));
      expect(retro.jobs, isEmpty);
      final growthCompact = coordinator.buildCompactStatus();
      expect(growthCompact['triageSkippedCount'], greaterThanOrEqualTo(1));

      // Explicit manual reflect MUST bypass triage and enqueue/run job.
      final reflectRes = await started.client.sendRequest(
        AcpMethods.reflect,
        <String, dynamic>{'sessionId': started.sessionId, 'wait': true},
      ) as Map<String, dynamic>;
      expect(reflectRes['status'], equals('noop'));
      expect(retro.jobs, hasLength(1));

      // Verify internalGateCalls counter in _fm_agent_os/decision/status.
      final decStatus = await started.client.sendRequest(
        AcpMethods.decisionStatus,
        <String, dynamic>{'cwd': botHome.path, 'agentHomeDir': botHome.path},
      ) as Map<String, dynamic>;
      final stats = decStatus['stats'] as Map<String, dynamic>;
      expect(stats['internalGateCalls'], greaterThanOrEqualTo(3));

      // Disposing AcpServer clears RuntimeDecisionEvaluationPort ([D-3012]).
      await started.server.dispose();
      expect(started.server.decisionEvaluationPort, isNull);
    });
  });
}
