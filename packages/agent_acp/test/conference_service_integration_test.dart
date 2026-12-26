import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/cli_permission_and_stdin.dart';
import 'package:agent_acp/src/cli/cli_session_renderer.dart';
import 'package:agent_acp/src/cli/cli_slash_commands.dart';
import 'package:agent_conference/agent_conference.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

/// Deterministic mock LLM driver for `conference` integration tests.
final class _ScriptedConferenceLlmDriver implements LlmDriver {
  _ScriptedConferenceLlmDriver(this._responder);

  final Future<List<LlmStreamEvent>> Function(LlmChatRequest req) _responder;
  int callCount = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    callCount += 1;
    final events = await _responder(request);
    for (final e in events) {
      yield e;
    }
  }
}

List<LlmStreamEvent> _textResponse(String text) {
  return <LlmStreamEvent>[
    LlmTextDelta(text),
    LlmDoneEvent(
      LlmChatResponse(
        content: text,
        usage: const LlmUsageTelemetry(
          promptTokens: 20,
          completionTokens: 10,
          durationMs: 10,
        ),
      ),
    ),
  ];
}

List<LlmStreamEvent> _toolCallResponse({
  required String id,
  required String name,
  required Map<String, dynamic> args,
}) {
  final call = LlmToolCallSpec(
    id: id,
    name: name,
    arguments: args,
  );
  return <LlmStreamEvent>[
    LlmToolCallEvent(call),
    LlmDoneEvent(
      LlmChatResponse(
        content: '',
        toolCalls: <LlmToolCallSpec>[call],
        usage: const LlmUsageTelemetry(
          promptTokens: 25,
          completionTokens: 15,
          durationMs: 10,
        ),
        finishReason: 'tool_calls',
      ),
    ),
  ];
}

Directory _createBotHomeWithPersonas({String prefix = 'fm_conf_acp_'}) {
  return initTempJjRepo(
    prefix: prefix,
    initialFiles: const <String, String>{
      'SOUL.md': '# Default Lead\n',
      'AGENTS.md': '# Default Agents\n',
      'profiles/architect/SOUL.md': '# Architect\n',
      'profiles/architect/manifest.json':
          '{"displayName":"Architect","description":"Architecture specialist"}\n',
      'profiles/reviewer/SOUL.md': '# Reviewer\n',
      'profiles/reviewer/manifest.json':
          '{"displayName":"Reviewer","description":"Security reviewer"}\n',
    },
    initialCommit: true,
  );
}

Future<({
  AcpServer server,
  JsonRpcPeer client,
  List<({String method, Map<String, dynamic> params})> notifications,
})> _startConferenceServer({
  required String botHomePath,
  required _ScriptedConferenceLlmDriver driver,
  Set<String>? enabledServiceIds,
  List<SystemService>? services,
  bool enableKanban = true,
}) async {
  final pair = InMemoryAcpStreamPair();
  final notifications = <({String method, Map<String, dynamic> params})>[];

  final server = AcpServer(
    peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
    config: AcpServerConfig(
      startupModel: 'local-ollama/test-model',
      defaultAgentHomeDir: botHomePath,
      enableKanban: enableKanban,
      enabledServiceIds: enabledServiceIds,
      services: services,
      bootstrapFactory: (cfg) {
        final router = LlmRouter(
          drivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
        );
        return KernelBootstrap.create(cfg.copyWith(llmRouter: router));
      },
    ),
  );
  final client = JsonRpcPeer(
    input: pair.clientIn,
    output: pair.clientOut,
    onNotification: (method, params) {
      notifications.add((method: method, params: params));
    },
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
    'clientInfo': <String, dynamic>{'name': 'test', 'version': '0.1.0'},
    'clientCapabilities': <String, dynamic>{},
  });

  return (server: server, client: client, notifications: notifications);
}

/// Mock daemon script for testing `AcpCliRunner` Bot Mode startup when
/// `conference` is disabled (`--profile coding` / `--disable-service conference`).
const String _mockProfileAwareDaemonSource = r'''
import 'dart:async';
import 'dart:convert';
import 'dart:io';

Future<void> main(List<String> args) async {
  var sessionSeq = 0;

  void sendFrame(Map<String, dynamic> frame) {
    stdout.writeln(jsonEncode(frame));
  }

  await for (final line
      in stdin.transform(utf8.decoder).transform(const LineSplitter())) {
    if (line.trim().isEmpty) continue;
    final msg = jsonDecode(line) as Map<String, dynamic>;
    final method = msg['method'] as String?;
    final id = msg['id'];
    final params = msg['params'] is Map
        ? Map<String, dynamic>.from(msg['params'] as Map)
        : <String, dynamic>{};

    if (method == null || id == null) continue;

    switch (method) {
      case 'initialize':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'protocolVersion': 1,
            'agentInfo': {'name': 'mock_profile_daemon', 'version': '0.1.0'},
          },
        });
      case 'session/new':
        sessionSeq += 1;
        final meta = params['_meta'] is Map
            ? Map<String, dynamic>.from(params['_meta'] as Map)
            : <String, dynamic>{};
        final personaId = (meta['fm_agent_os/personaId'] as String?) ?? 'default';
        final contextId =
            (meta['fm_agent_os/contextId'] as String?) ?? 'chat:direct:$personaId';
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'sessionId': 'sess_${personaId}_$sessionSeq',
            'configOptions': [
              {
                'id': 'model',
                'currentValue': 'local-ollama/test-model',
                'options': [
                  {'value': 'local-ollama/test-model', 'name': 'Test'},
                ],
              },
            ],
            '_meta': {
              'fm_agent_os/executionRoots': {
                'personaId': personaId,
                if (meta['fm_agent_os/agentHomeDir'] != null)
                  'agentHomeDir': meta['fm_agent_os/agentHomeDir'],
                'targetWorkspaceDir': params['cwd'],
              },
              'fm_agent_os/sessionKey': {
                'personaId': personaId,
                'contextId': contextId,
              },
            },
          },
        });
      case 'session/prompt':
        final sid = params['sessionId'] as String?;
        sendFrame({
          'jsonrpc': '2.0',
          'method': 'session/update',
          'params': {
            'sessionId': sid,
            'update': {
              'sessionUpdate': 'agent_message_chunk',
              'content': {
                'type': 'text',
                'text': 'DIRECT_FALLBACK_REPLY_OK',
              },
            },
          },
        });
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'result': {
            'stopReason': 'end_turn',
            '_meta': {
              'fm_agent_os/turnSummary': {'ok': true, 'totalTokensUsed': 10},
            },
          },
        });
      case '_fm_agent_os/group_chat_send':
      case '_fm_agent_os/group_chat_cancel':
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'error': {
            'code': -32601,
            'message': 'Method not found: $method',
          },
        });
      default:
        sendFrame({
          'jsonrpc': '2.0',
          'id': id,
          'error': {
            'code': -32601,
            'message': 'Unknown method: $method',
          },
        });
    }
  }
}
''';

void main() {
  group('ConferenceSystemService ACP integration [REQ-01, REQ-02, REQ-04, REQ-05, REQ-06]', () {
    test('mounted conference runs brainstorm, delphi, and debate via RPC, emits chat_event with protocol, and rejects invalid protocol with zero side effects', () async {
      final botHome = _createBotHomeWithPersonas(prefix: 'fm_conf_3proto_');
      var turnSeq = 0;
      final driver = _ScriptedConferenceLlmDriver((req) async {
        turnSeq += 1;
        final userText = req.prompt.messages.last.content;
        if (userText.contains('[PASS]')) {
          return _textResponse('[PASS]');
        }
        return _textResponse('Reply #$turnSeq');
      });

      final started = await _startConferenceServer(
        botHomePath: botHome.path,
        driver: driver,
      );

      expect(started.server.findService<ConferenceSystemService>(), isNotNull);
      expect(
        started.server.rpcRouter.registeredRequestMethods.length,
        equals(65),
      );
      expect(SyscallCatalog.coreEntries.length, equals(43));

      // 1. Invalid protocol -> -32602 INVALID_CONFERENCE_PROTOCOL, zero side effects.
      await expectLater(
        started.client.sendRequest(AcpMethods.groupChatSend, <String, dynamic>{
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
          'message': 'Should not be recorded',
          'protocol': 'invalid_proto',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having(
                (e) => (e.data as Map<String, dynamic>?)?['reason'],
                'reason',
                'INVALID_CONFERENCE_PROTOCOL',
              ),
        ),
      );
      final histAfterInvalid = await started.client.sendRequest(
        AcpMethods.chatHistory,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'mode': 'group',
        },
      ) as Map<String, dynamic>;
      expect(histAfterInvalid['entries'], isEmpty);
      expect(
        started.notifications.where((n) => n.method == AcpNotifications.chatEvent),
        isEmpty,
      );

      // 2. brainstorm (default when omitted)
      final bsRes = await started.client.sendRequest(
        AcpMethods.groupChatSend,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
          'message': 'Brainstorm topic',
          'maxBotTurns': 2,
        },
      ) as Map<String, dynamic>;
      expect(bsRes['ok'], isTrue);
      expect(bsRes['protocol'], equals('brainstorm'));
      expect(bsRes['botTurnsExecuted'], greaterThanOrEqualTo(1));

      // 3. delphi
      started.notifications.clear();
      final delphiRes = await started.client.sendRequest(
        AcpMethods.groupChatSend,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
          'message': 'Delphi topic @default @architect',
          'protocol': 'delphi',
          'maxBotTurns': 4,
        },
      ) as Map<String, dynamic>;
      expect(delphiRes['ok'], isTrue);
      expect(delphiRes['protocol'], equals('delphi'));
      final delphiFinished = started.notifications
          .where(
            (n) =>
                n.method == AcpNotifications.chatEvent &&
                n.params['eventKind'] == 'group_round_finished',
          )
          .toList();
      expect(delphiFinished, hasLength(1));
      expect(delphiFinished.single.params['protocol'], equals('delphi'));

      // 4. debate
      final debateRes = await started.client.sendRequest(
        AcpMethods.groupChatSend,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
          'message': 'Debate topic @default @architect @reviewer',
          'protocol': 'debate',
          'maxBotTurns': 4,
        },
      ) as Map<String, dynamic>;
      expect(debateRes['ok'], isTrue);
      expect(debateRes['protocol'], equals('debate'));

      // 5. chat_new_session(mode: 'group') clears timeline
      final resetRes = await started.client.sendRequest(
        AcpMethods.chatNewSession,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'mode': 'group',
        },
      ) as Map<String, dynamic>;
      expect(resetRes['ok'], isTrue);
      expect(resetRes['clearedTimeline'], isTrue);

      final histAfterReset = await started.client.sendRequest(
        AcpMethods.chatHistory,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'mode': 'group',
        },
      ) as Map<String, dynamic>;
      expect(histAfterReset['entries'], isEmpty);
    });

    test('unmounted conference fails closed (-32601 / -32602 CONFERENCE_SERVICE_NOT_MOUNTED) while 1:1 chat works normally', () async {
      final botHome = _createBotHomeWithPersonas(prefix: 'fm_conf_unmounted_');
      final driver = _ScriptedConferenceLlmDriver(
        (_) async => _textResponse('Direct 1:1 reply ok'),
      );

      final codingIds = ServiceProfileResolver.resolveFromArgs(
        const <String>['--profile', 'coding'],
      ).enabledServiceIdSet;
      final started = await _startConferenceServer(
        botHomePath: botHome.path,
        driver: driver,
        enabledServiceIds: codingIds,
      );

      expect(started.server.findService<ConferenceSystemService>(), isNull);

      // group_chat_send / group_chat_cancel -> -32601
      for (final method in const <String>[
        AcpMethods.groupChatSend,
        AcpMethods.groupChatCancel,
      ]) {
        await expectLater(
          started.client.sendRequest(method, <String, dynamic>{
            'agentHomeDir': botHome.path,
            'cwd': botHome.path,
            'message': 'hi',
          }),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => e.code,
              'code',
              JsonRpcErrorCodes.methodNotFound,
            ),
          ),
        );
      }

      // chat_history(mode: 'group') & chat_new_session(mode: 'group') -> -32602 CONFERENCE_SERVICE_NOT_MOUNTED
      for (final method in const <String>[
        AcpMethods.chatHistory,
        AcpMethods.chatNewSession,
      ]) {
        await expectLater(
          started.client.sendRequest(method, <String, dynamic>{
            'agentHomeDir': botHome.path,
            'mode': 'group',
          }),
          throwsA(
            isA<JsonRpcException>()
                .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
                .having(
                  (e) => (e.data as Map<String, dynamic>?)?['reason'],
                  'reason',
                  'CONFERENCE_SERVICE_NOT_MOUNTED',
                ),
          ),
        );
      }

      // 1:1 chat_history(mode: 'single') -> succeeds with isGroupActive: false
      final singleHist = await started.client.sendRequest(
        AcpMethods.chatHistory,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'mode': 'single',
          'personaId': 'default',
        },
      ) as Map<String, dynamic>;
      expect(singleHist['mode'], equals('single'));
      expect(singleHist['isGroupActive'], isFalse);

      // 1:1 session/new + session/prompt succeeds
      final newRes = await started.client.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': botHome.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            AcpMetaKeys.agentHomeDir: botHome.path,
            AcpMetaKeys.personaId: 'default',
            AcpMetaKeys.contextId: 'chat:direct:default',
          },
        },
      ) as Map<String, dynamic>;
      final sid = newRes['sessionId'] as String;
      final promptRes = await started.client.sendRequest(
        AcpMethods.sessionPrompt,
        <String, dynamic>{
          'sessionId': sid,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'Hello 1:1'},
          ],
        },
      ) as Map<String, dynamic>;
      expect(promptRes['stopReason'], equals('end_turn'));

      // 1:1 chat_new_session(mode: 'single') succeeds
      final singleReset = await started.client.sendRequest(
        AcpMethods.chatNewSession,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'mode': 'single',
          'personaId': 'default',
        },
      ) as Map<String, dynamic>;
      expect(singleReset['ok'], isTrue);
    });

    test('active conference discussion blocks workspace_switch(detachBotHome: true) with BOT_JOBS_ACTIVE via hasActiveBotHomeJobs', () async {
      final botHome = _createBotHomeWithPersonas(prefix: 'fm_conf_detach_');
      final otherRepo = initTempJjRepo(
        prefix: 'fm_conf_other_',
        initialFiles: const <String, String>{'README.md': '# Other\n'},
        initialCommit: true,
      );

      final llmStarted = Completer<void>();
      final releaseLlm = Completer<void>();
      final driver = _ScriptedConferenceLlmDriver((req) async {
        if (!llmStarted.isCompleted) {
          llmStarted.complete();
        }
        await releaseLlm.future;
        return _textResponse('Finished after release');
      });

      final started = await _startConferenceServer(
        botHomePath: botHome.path,
        driver: driver,
      );

      // Start group discussion in background.
      final groupFuture = started.client.sendRequest(
        AcpMethods.groupChatSend,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'cwd': botHome.path,
          'message': 'Hold discussion open',
          'maxBotTurns': 1,
        },
      );
      await llmStarted.future.timeout(const Duration(seconds: 5));

      // Attempt to detach Bot Home while active -> BOT_JOBS_ACTIVE.
      await expectLater(
        started.client.sendRequest(
          AcpMethods.workspaceSwitch,
          <String, dynamic>{
            'cwd': otherRepo.path,
            'detachBotHome': true,
          },
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.serverError)
              .having(
                (e) => (e.data as Map<String, dynamic>?)?['reason'],
                'reason',
                'BOT_JOBS_ACTIVE',
              ),
        ),
      );

      // Release discussion and wait for completion.
      releaseLlm.complete();
      final groupRes = await groupFuture as Map<String, dynamic>;
      expect(groupRes['ok'], isTrue);

      // Now detach succeeds.
      final switchRes = await started.client.sendRequest(
        AcpMethods.workspaceSwitch,
        <String, dynamic>{
          'cwd': otherRepo.path,
          'detachBotHome': true,
        },
      ) as Map<String, dynamic>;
      expect(switchRes['ok'], isTrue);
      expect(switchRes['botMode'], isFalse);
    });

    test('CLI /use group [brainstorm|delphi|debate] switches protocol, preserves state on invalid input, and sends protocol in group_chat_send', () async {
      final pair = InMemoryAcpStreamPair();
      final sentProtocols = <String?>[];
      final serverPeer = JsonRpcPeer(
        input: pair.serverIn,
        output: pair.serverOut,
        onRequest: (method, params) async {
          if (method == AcpMethods.groupChatSend) {
            final proto = params['protocol'] as String?;
            sentProtocols.add(proto);
            return <String, dynamic>{
              'ok': true,
              'groupRunId': 'grp_test',
              'protocol': proto ?? 'brainstorm',
              'botTurnsExecuted': 1,
              'maxBotTurns': 6,
              'stopReason': 'converged_all_pass',
              'passCount': 0,
              'speakers': const <String>['default'],
              'appendedEntries': const <Map<String, dynamic>>[
                <String, dynamic>{
                  'kind': 'bot_message',
                  'personaId': 'default',
                  'text': 'Mock group reply',
                },
              ],
            };
          }
          throw JsonRpcException(
            JsonRpcErrorCodes.methodNotFound,
            'Unhandled: $method',
          );
        },
      );
      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
      );
      addTearDown(() async {
        await serverPeer.close();
        await clientPeer.close();
        await pair.close();
      });

      final out = StringBuffer();
      final state = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: '/repo',
        agentHomeDir: '/bot',
        targetKind: CliTargetKind.group,
      );
      state.registerDirectSession(
        CliPersonaSessionEntry(
          personaId: 'default',
          contextId: 'chat:direct:default',
          sessionId: 'sess_default_1',
        ),
      );
      final renderer = CliSessionRenderer(out: out, useColor: false);
      final permissionHandler = CliPermissionHandler(
        out: out,
        policy: CliPermissionPolicy.parse('reject_once'),
        renderer: renderer,
      );
      final handler = CliSlashCommandHandler(
        out: out,
        peer: clientPeer,
        state: state,
        renderer: renderer,
        permissionHandler: permissionHandler,
      );

      // Default `/use` prints current target + protocol=brainstorm
      final use0 = await handler.tryHandle('/use');
      expect(use0?.failed, isFalse);
      expect(
        out.toString(),
        contains('[Target] current=group (chat:group) protocol=brainstorm'),
      );

      // `/use group delphi`
      out.clear();
      final useDelphi = await handler.tryHandle('/use group delphi');
      expect(useDelphi?.failed, isFalse);
      expect(state.targetKind, equals(CliTargetKind.group));
      expect(state.groupProtocol, equals('delphi'));
      expect(
        out.toString(),
        contains('Switched to group chat (chat:group). [protocol=delphi]'),
      );

      // Invalid protocol leaves state untouched
      out.clear();
      final useBad = await handler.tryHandle('/use group unknown_proto');
      expect(useBad?.failed, isTrue);
      expect(state.groupProtocol, equals('delphi'));
      expect(out.toString(), contains('Unknown group protocol'));

      // `/use group` preserves current protocol (`delphi`)
      out.clear();
      final useGroupAgain = await handler.tryHandle('/use group');
      expect(useGroupAgain?.failed, isFalse);
      expect(state.groupProtocol, equals('delphi'));

      // Sending a group turn passes `protocol: 'delphi'` and renders protocol
      out.clear();
      final turn1 = await handler.turnExecutor.executePromptTurn('Evaluate X');
      expect(turn1.failed, isFalse);
      expect(sentProtocols, equals(<String?>['delphi']));
      expect(out.toString(), contains('[Group Round] protocol=delphi'));

      // `/use group debate`
      final useDebate = await handler.tryHandle('/use group debate');
      expect(useDebate?.failed, isFalse);
      expect(state.groupProtocol, equals('debate'));
      final turn2 = await handler.turnExecutor.executePromptTurn('Debate Y');
      expect(turn2.failed, isFalse);
      expect(sentProtocols, equals(<String?>['delphi', 'debate']));

      // evictDeletedPersona respects conferenceEnabled=false -> @default fallback
      final stateNoConf = CliSessionState(
        cliMode: ResolvedCliMode.bot,
        cwd: '/repo',
        agentHomeDir: '/bot',
        conferenceEnabled: false,
      );
      final defEntry = CliPersonaSessionEntry(
        personaId: 'default',
        contextId: 'chat:direct:default',
        sessionId: 'sess_def',
      );
      final archEntry = CliPersonaSessionEntry(
        personaId: 'architect',
        contextId: 'chat:direct:architect',
        sessionId: 'sess_arch',
      );
      stateNoConf.registerDirectSession(defEntry);
      stateNoConf.activateDirectEntry(archEntry);
      expect(stateNoConf.evictDeletedPersona('architect'), isTrue);
      expect(stateNoConf.targetKind, equals(CliTargetKind.direct));
      expect(stateNoConf.activeDirectPersonaId, equals('default'));
    });

    test('CLI Bot Mode startup with --profile coding or --disable-service conference falls back to @default 1:1 target', () async {
      final botHome = _createBotHomeWithPersonas(prefix: 'fm_cli_fallback_');
      final scriptDir = createTempTestDir('fm_cli_mock_daemon_');
      final scriptFile = File(p.join(scriptDir.path, 'mock_daemon.dart'))
        ..writeAsStringSync(_mockProfileAwareDaemonSource);

      for (final profileFlags in const <List<String>>[
        <String>['--profile', 'coding'],
        <String>['--disable-service', 'conference'],
      ]) {
        final out = StringBuffer();
        final err = StringBuffer();
        final runner = AcpCliRunner(
          out: out,
          err: err,
          stdinStream: const Stream<List<int>>.empty(),
          daemonLaunchOverride: (_) => DaemonLaunchSpec(
            executable: Platform.resolvedExecutable,
            arguments: <String>[scriptFile.path],
          ),
        );

        final code = await runner.run(<String>[
          '--bot-home',
          botHome.path,
          '--cwd',
          botHome.path,
          '--daemon',
          scriptFile.path,
          '--permission-policy',
          'reject_once',
          ...profileFlags,
          '--batch-commands',
          'Hello without conference\n/use\n/quit',
        ]);

        expect(code, equals(0), reason: 'stderr=$err\nstdout=$out');
        expect(out.toString(), contains('DIRECT_FALLBACK_REPLY_OK'));
        expect(out.toString(), contains('[Target] current=@default'));
        expect(out.toString(), isNot(contains('-32601')));
      }
    });

    test('AcpServer session invokes sys_service_list, sys_service_describe, and sys_service_call(conference_convene) without polluting chat:group', () async {
      final botHome = _createBotHomeWithPersonas(prefix: 'fm_conf_convene_acp_');
      var parentStep = 0;
      String? parentSessionId;
      final driver = _ScriptedConferenceLlmDriver((req) async {
        // Distinguish parent session vs child convene sessions by sessionId.
        final isChildConvene =
            parentSessionId != null && req.sessionId != parentSessionId;
        if (isChildConvene) {
          return _textResponse('Child specialist assessment');
        }

        parentStep += 1;
        if (parentStep == 1) {
          return _toolCallResponse(
            id: 'call_1',
            name: 'sys_service_list',
            args: const <String, dynamic>{},
          );
        }
        if (parentStep == 2) {
          return _toolCallResponse(
            id: 'call_2',
            name: 'sys_service_describe',
            args: const <String, dynamic>{
              'serviceId': 'conference',
              'command': 'conference_convene',
            },
          );
        }
        if (parentStep == 3) {
          return _toolCallResponse(
            id: 'call_3',
            name: 'sys_service_call',
            args: const <String, dynamic>{
              'serviceId': 'conference',
              'command': 'conference_convene',
              'arguments': <String, dynamic>{
                'topic': 'Should we cache token counts in memory?',
                'protocol': 'delphi',
                'participants': <String>['default', 'architect'],
                'maxBotTurns': 3,
              },
            },
          );
        }
        // Inspect the tool result from step 3 to ensure JSON roundtrip succeeded.
        final lastToolMsg = req.prompt.messages.lastWhere(
          (m) => m.role == ProjectedRole.tool,
          orElse: () => ProjectedMessage(
            role: ProjectedRole.tool,
            content: '{}',
          ),
        );
        final decoded = jsonDecode(lastToolMsg.content) as Map<String, dynamic>;
        final data = decoded['data'] as Map<String, dynamic>?;
        final summary = data?['summary'] ?? data?['protocol'] ?? 'missing';
        return _textResponse('Convene completed: $summary');
      });

      final started = await _startConferenceServer(
        botHomePath: botHome.path,
        driver: driver,
      );

      final newRes = await started.client.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': botHome.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            AcpMetaKeys.agentHomeDir: botHome.path,
            AcpMetaKeys.personaId: 'default',
            AcpMetaKeys.contextId: 'chat:direct:default',
          },
        },
      ) as Map<String, dynamic>;
      final sid = newRes['sessionId'] as String;
      parentSessionId = sid;

      started.notifications.clear();
      final promptRes = await started.client.sendRequest(
        AcpMethods.sessionPrompt,
        <String, dynamic>{
          'sessionId': sid,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{
              'type': 'text',
              'text': 'Convene a quick conference on token caching.',
            },
          ],
        },
      ) as Map<String, dynamic>;

      expect(promptRes['stopReason'], equals('end_turn'));
      expect(parentStep, equals(4));

      // Verify zero chat:group pollution and zero chat_event notifications from convene.
      final groupHist = await started.client.sendRequest(
        AcpMethods.chatHistory,
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'mode': 'group',
        },
      ) as Map<String, dynamic>;
      expect(groupHist['entries'], isEmpty);
      expect(
        started.notifications.where((n) => n.method == AcpNotifications.chatEvent),
        isEmpty,
      );
    });
  });
}
