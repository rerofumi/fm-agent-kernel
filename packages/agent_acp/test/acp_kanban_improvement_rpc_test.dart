import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver({
    required this.providerId,
    required this.handler,
  });

  @override
  final LlmProviderId providerId;

  final List<LlmStreamEvent> Function(LlmChatRequest request, int callIndex)
      handler;

  int _callCount = 0;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    _callCount += 1;
    final events = handler(request, _callCount);
    for (final event in events) {
      yield event;
    }
  }
}

const _dummyUsage = LlmUsageTelemetry(
  promptTokens: 20,
  completionTokens: 5,
  durationMs: 10,
);

LlmDoneEvent _doneWithTools(
  List<LlmToolCallSpec> toolCalls, {
  String content = '',
}) {
  return LlmDoneEvent(
    LlmChatResponse(
      content: content,
      toolCalls: toolCalls,
      usage: _dummyUsage,
    ),
  );
}

LlmDoneEvent _doneText(String content) {
  return LlmDoneEvent(
    LlmChatResponse(
      content: content,
      usage: _dummyUsage,
    ),
  );
}

Future<void> _seedBotHome(
  Directory botHome, {
  Map<String, String> profiles = const <String, String>{},
}) async {
  initJjRepoAt(
    botHome.path,
    initialFiles: <String, String>{
      'SOUL.md': '# Default Partner\n',
      'AGENTS.md': '# Agents\n',
      'MEMORY.md': '# Memory\n',
      'WORKSPACE.md': '# Workspace\n',
      'profile.yaml':
          'display_name: Partner Lead\npreferred_model: local-ollama/qwen3.8:27b\n',
      for (final entry in profiles.entries) ...<String, String>{
        'profiles/${entry.key}/SOUL.md': '# ${entry.key}\n',
        'profiles/${entry.key}/AGENTS.md': '# Agents\n',
        'profiles/${entry.key}/MEMORY.md': '# Memory\n',
        'profiles/${entry.key}/WORKSPACE.md': '# Workspace\n',
        'profiles/${entry.key}/profile.yaml': entry.value,
      },
    },
    initialCommit: true,
    initialCommitMessage: 'seed bot home',
  );
}

void main() {
  group(
      'WP-3 ACP Kanban Improvement RPCs & Tool Meta [D-1502][D-1504][D-1505][D-1513]',
      () {
    test(
      'runtime_settings_get/set defaults, validation, atomic rejection, resident session resync, and status fields [D-1505][D-1513]',
      () async {
        final root = createTempTestDir('acp_wp3_limits_');
        final repoDir = initJjRepoAt(
          p.join(root.path, 'repo'),
          initialFiles: const <String, String>{'README.md': '# Repo\n'},
          initialCommit: true,
        );

        final fakeLocal = _ScriptedLlmDriver(
          providerId: LlmProviderId.localOllama,
          handler: (req, callIdx) {
            return <LlmStreamEvent>[
              _doneWithTools(
                <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'c_$callIdx',
                    name: 'sys_read_lines',
                    arguments: const <String, dynamic>{
                      'path': '/workspace/README.md',
                    },
                  ),
                ],
              ),
            ];
          },
        );

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            startupFallbackModel: 'local-ollama/qwen3.8:27b',
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: fakeLocal,
                },
              ),
            ),
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await server.dispose();
          await clientPeer.close();
          await serverPeer.close();
          await pair.close();
        });

        await clientPeer.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });

        // 1. Initial defaults: chat=64, kanban=200
        final initial = await clientPeer.sendRequest(
          '_fm_agent_os/runtime_settings_get',
          const <String, dynamic>{},
        ) as Map<String, dynamic>;
        expect(initial['chatMaxStepsPerTurn'], equals(64));
        expect(initial['kanbanMaxStepsPerTurn'], equals(200));
        expect(initial['minAllowedStepsPerTurn'], equals(1));
        expect(initial['maxAllowedStepsPerTurn'], equals(1000));
        expect(initial['explicitMaxSyscallsPerTurn'], isNull);
        expect(
          initial['startupFallbackModel'],
          equals('local-ollama/qwen3.8:27b'),
        );
        expect(initial['defaultModelId'], equals('local-ollama/gemma4:12b'));

        // Daemon-wide status includes runtimeSettings & board.activeReviewCardIds
        final daemonStatus = await clientPeer.sendRequest(
          '_fm_agent_os/status',
          const <String, dynamic>{},
        ) as Map<String, dynamic>;
        expect(daemonStatus['runtimeSettings'], isA<Map<String, dynamic>>());
        expect(
          (daemonStatus['board'] as Map<String, dynamic>)['activeReviewCardIds'],
          isA<List<dynamic>>(),
        );

        // Create a resident chat session
        final newRes =
            await clientPeer.sendRequest('session/new', <String, dynamic>{
          'cwd': repoDir.path,
          'mcpServers': const <Object>[],
        }) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;
        final managed = server.actorManager.getActiveById(sessionId)!;
        expect(managed.bootstrap.leadAgent.maxStepsPerTurn, equals(64));
        expect(managed.bootstrap.pcb.quota.maxSyscallCountPerTurn, equals(512));

        // Session-scoped status includes runtimeSettings and primarySessionModel
        final sessionStatus = await clientPeer.sendRequest(
          '_fm_agent_os/status',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        final primaryModel =
            sessionStatus['primarySessionModel'] as Map<String, dynamic>;
        expect(
          primaryModel['effectiveModel'],
          equals('local-ollama/qwen3.8:27b'),
        );
        expect(primaryModel['selectedLayer'], equals('startup_fallback_model'));
        expect(primaryModel['sessionSelectedModel'], isNull);

        // 2. Invalid inputs rejected atomically with -32602 (EINVAL: INVALID_MAX_STEPS)
        final invalidPayloads = <Map<String, dynamic>>[
          const <String, dynamic>{},
          const <String, dynamic>{'chatMaxStepsPerTurn': 0},
          const <String, dynamic>{'chatMaxStepsPerTurn': -1},
          const <String, dynamic>{'kanbanMaxStepsPerTurn': 1001},
          const <String, dynamic>{'chatMaxStepsPerTurn': '32'},
          const <String, dynamic>{'kanbanMaxStepsPerTurn': 10.5},
          const <String, dynamic>{'chatMaxStepsPerTurn': true},
          // Atomic: one valid + one invalid -> neither mutates
          const <String, dynamic>{
            'chatMaxStepsPerTurn': 12,
            'kanbanMaxStepsPerTurn': 1001,
          },
        ];
        for (final bad in invalidPayloads) {
          await expectLater(
            () => clientPeer.sendRequest(
              '_fm_agent_os/runtime_settings_set',
              bad,
            ),
            throwsA(
              isA<JsonRpcException>()
                  .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
                  .having(
                    (e) => (e.data as Map<String, dynamic>?)?['code'],
                    'data.code',
                    'EINVAL',
                  )
                  .having(
                    (e) => (e.data as Map<String, dynamic>?)?['reason'],
                    'data.reason',
                    'INVALID_MAX_STEPS',
                  ),
            ),
          );
        }
        // Values remain completely untouched after rejected updates
        final afterBad = await clientPeer.sendRequest(
          '_fm_agent_os/runtime_settings_get',
          const <String, dynamic>{},
        ) as Map<String, dynamic>;
        expect(afterBad['chatMaxStepsPerTurn'], equals(64));
        expect(afterBad['kanbanMaxStepsPerTurn'], equals(200));

        // 3. Dynamic update immediately resyncs resident session without restart
        final updated = await clientPeer.sendRequest(
          '_fm_agent_os/runtime_settings_set',
          const <String, dynamic>{
            'chatMaxStepsPerTurn': 3,
            'kanbanMaxStepsPerTurn': 250,
          },
        ) as Map<String, dynamic>;
        expect(updated['chatMaxStepsPerTurn'], equals(3));
        expect(updated['kanbanMaxStepsPerTurn'], equals(250));
        expect(managed.bootstrap.leadAgent.maxStepsPerTurn, equals(3));
        expect(managed.bootstrap.pcb.quota.maxSyscallCountPerTurn, equals(256));

        // Running a prompt on the already-resident session stops at 3 steps
        final promptRes = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': const <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'Loop forever'},
            ],
          },
        ) as Map<String, dynamic>;
        expect(promptRes['stopReason'], equals('max_tokens'));
        final summary = (promptRes['_meta']
                as Map<String, dynamic>)['fm_agent_os/turnSummary']
            as Map<String, dynamic>;
        expect(summary['steps'], equals(3));
        expect(
          (summary['error'] as Map<String, dynamic>)['reason'],
          equals('MAX_STEPS_EXCEEDED'),
        );
      },
    );

    test(
      'session/set_config_option(model=default) clears 1on1 override and persona_list resolves active cwd .env [D-1504][D-1513]',
      () async {
        final root = createTempTestDir('acp_wp3_model_persona_');
        final botHome = Directory(p.join(root.path, 'bot_home'));
        await _seedBotHome(
          botHome,
          profiles: const <String, String>{
            'architect':
                'display_name: Architect\npreferred_model: openai/gpt-5.4\nfallback_model: local-ollama/qwen3.8:27b\n',
          },
        );
        final repoDir = initJjRepoAt(
          p.join(root.path, 'repo'),
          initialFiles: const <String, String>{
            'README.md': '# Target Repo\n',
            '.agent_os/.env': 'OPENAI_API_KEY=sk-test-cwd-key-12345\n',
          },
          initialCommit: true,
        );

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            defaultAgentHomeDir: botHome.path,
            startupModel: 'local-ollama/ministral-3:14b',
            openAiBaseUrl: 'http://127.0.0.1:1/v1',
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: _ScriptedLlmDriver(
                    providerId: LlmProviderId.localOllama,
                    handler: (_, _) => <LlmStreamEvent>[_doneText('ok')],
                  ),
                  LlmProviderId.openai: _ScriptedLlmDriver(
                    providerId: LlmProviderId.openai,
                    handler: (_, _) => <LlmStreamEvent>[_doneText('ok')],
                  ),
                },
              ),
            ),
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await server.dispose();
          await clientPeer.close();
          await serverPeer.close();
          await pair.close();
        });

        await clientPeer.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });

        // Open 1on1 direct session for architect targeting repoDir
        final newRes =
            await clientPeer.sendRequest('session/new', <String, dynamic>{
          'cwd': repoDir.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHome.path,
            'fm_agent_os/personaId': 'architect',
            'fm_agent_os/contextId': 'chat:direct:architect',
          },
        }) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        // 1. persona_list with cwd picks up repoDir/.agent_os/.env -> openai/gpt-5.4 allowed!
        final listInitial = await clientPeer.sendRequest(
          '_fm_agent_os/persona_list',
          <String, dynamic>{
            'agentHomeDir': botHome.path,
            'cwd': repoDir.path,
          },
        ) as Map<String, dynamic>;
        final personasInitial = (listInitial['personas'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        final archInitial =
            personasInitial.firstWhere((e) => e['personaId'] == 'architect');
        expect(archInitial['baseEffectiveModel'], equals('openai/gpt-5.4'));
        expect(
          archInitial['baseModelResolutionLayer'],
          equals('persona_preferred_model'),
        );
        expect(
          archInitial['directChatEffectiveModel'],
          equals('openai/gpt-5.4'),
        );
        expect(archInitial['sessionSelectedModel'], isNull);
        expect(archInitial['modelPolicyWarning'], isNull);
        expect(archInitial['manifest'], isNotNull);

        // 2. Set explicit 1on1 GUI model override
        final setRes = await clientPeer.sendRequest(
          'session/set_config_option',
          <String, dynamic>{
            'sessionId': sessionId,
            'configId': 'model',
            'value': 'local-ollama/ministral-3:14b',
          },
        ) as Map<String, dynamic>;
        expect(setRes.keys.toSet(), equals(<String>{'configOptions'}));

        final listOverridden = await clientPeer.sendRequest(
          '_fm_agent_os/persona_list',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        final archOverridden = (listOverridden['personas'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .firstWhere((e) => e['personaId'] == 'architect');
        expect(
          archOverridden['sessionSelectedModel'],
          equals('local-ollama/ministral-3:14b'),
        );
        expect(
          archOverridden['directChatEffectiveModel'],
          equals('local-ollama/ministral-3:14b'),
        );
        expect(
          archOverridden['directChatModelResolutionLayer'],
          equals('session_selected'),
        );
        // Base model (Group Chat / Kanban) remains untouched
        expect(archOverridden['baseEffectiveModel'], equals('openai/gpt-5.4'));
        expect(
          archOverridden['baseModelResolutionLayer'],
          equals('persona_preferred_model'),
        );

        // 3. Reset to 'default' -> clears Layer 2 and reverts to Persona Layer 3
        final resetRes = await clientPeer.sendRequest(
          'session/set_config_option',
          <String, dynamic>{
            'sessionId': sessionId,
            'configId': 'model',
            'value': 'default',
          },
        ) as Map<String, dynamic>;
        expect(resetRes.keys.toSet(), equals(<String>{'configOptions'}));
        final modelOpt = (resetRes['configOptions'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .firstWhere((o) => o['id'] == 'model');
        expect(modelOpt['currentValue'], equals('openai/gpt-5.4'));

        final listAfterReset = await clientPeer.sendRequest(
          '_fm_agent_os/persona_list',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        final archAfterReset = (listAfterReset['personas'] as List<dynamic>)
            .cast<Map<String, dynamic>>()
            .firstWhere((e) => e['personaId'] == 'architect');
        expect(archAfterReset['sessionSelectedModel'], isNull);
        expect(
          archAfterReset['directChatEffectiveModel'],
          equals('openai/gpt-5.4'),
        );
        expect(
          archAfterReset['directChatModelResolutionLayer'],
          equals('persona_preferred_model'),
        );

        // 4. Mode A non-suspended model reset must NOT create .agent_os/sessions/
        final modeARepo = initJjRepoAt(
          p.join(root.path, 'mode_a_repo'),
          initialFiles: const <String, String>{'a.txt': 'hi\n'},
          initialCommit: true,
        );
        final modeAPair = InMemoryAcpStreamPair();
        final modeAServerPeer = JsonRpcPeer(
          input: modeAPair.serverIn,
          output: modeAPair.serverOut,
        );
        final modeAServer = AcpServer(peer: modeAServerPeer);
        final modeAClient = JsonRpcPeer(
          input: modeAPair.clientIn,
          output: modeAPair.clientOut,
        );
        addTearDown(() async {
          await modeAServer.dispose();
          await modeAClient.close();
          await modeAServerPeer.close();
          await modeAPair.close();
        });
        await modeAClient.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });
        final modeASess = await modeAClient.sendRequest(
          'session/new',
          <String, dynamic>{
            'cwd': modeARepo.path,
            'mcpServers': const <Object>[],
          },
        ) as Map<String, dynamic>;
        final modeASid = modeASess['sessionId'] as String;
        await modeAClient.sendRequest(
          'session/set_config_option',
          <String, dynamic>{
            'sessionId': modeASid,
            'configId': 'model',
            'value': 'local-ollama/qwen3.8:27b',
          },
        );
        final modeAReset = await modeAClient.sendRequest(
          'session/set_config_option',
          <String, dynamic>{
            'sessionId': modeASid,
            'configId': 'model',
            'value': 'default',
          },
        ) as Map<String, dynamic>;
        expect(modeAReset.keys.toSet(), equals(<String>{'configOptions'}));
        expect(
          Directory(p.join(modeARepo.path, '.agent_os', 'sessions'))
              .existsSync(),
          isFalse,
        );
      },
    );

    test(
      'board_answer_input(continueRun: true), ECONFLICT on non-needs_input, and board_run_review [D-1513]',
      () async {
        final root = createTempTestDir('acp_wp3_board_');
        final botHome = Directory(p.join(root.path, 'bot_home'));
        await _seedBotHome(
          botHome,
          profiles: const <String, String>{
            'implementer':
                'display_name: Implementer\npreferred_model: local-ollama/qwen3.8:27b\n',
            'reviewer':
                'display_name: Reviewer\npreferred_model: local-ollama/qwen3.8:27b\n',
          },
        );
        final repoDir = initJjRepoAt(
          p.join(root.path, 'repo'),
          initialFiles: const <String, String>{'app.txt': 'v1\n'},
          initialCommit: true,
        );

        var reviewerCalls = 0;
        final fakeLocal = _ScriptedLlmDriver(
          providerId: LlmProviderId.localOllama,
          handler: (req, callIdx) {
            final sys = req.prompt.messages.map((m) => m.content).join('\n');
            if (sys.contains('# reviewer') || sys.contains('Reviewer')) {
              reviewerCalls += 1;
              if (reviewerCalls == 1) {
                return <LlmStreamEvent>[
                  _doneWithTools(
                    <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'rev_approve_1',
                        name: 'sys_board_transition',
                        arguments: const <String, dynamic>{
                          'cardId': 'card_rev',
                          'toState': 'done',
                          'comment': 'LGTM from manual board_run_review.',
                        },
                      ),
                    ],
                    content: 'Approving card now.',
                  ),
                ];
              }
              return <LlmStreamEvent>[_doneText('Review completed.')];
            }

            // Implementer: first 2 steps loop on read to hit kanbanMaxStepsPerTurn=2,
            // then after continueRun resumes, finish cleanly.
            if (callIdx <= 2) {
              return <LlmStreamEvent>[
                _doneWithTools(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'imp_step_$callIdx',
                      name: 'sys_read_lines',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/app.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[_doneText('Implementation finished!')];
          },
        );

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            defaultAgentHomeDir: botHome.path,
            kanbanMaxStepsPerTurn: 2,
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: fakeLocal,
                },
              ),
            ),
          ),
        );
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
        );
        addTearDown(() async {
          await server.dispose();
          await clientPeer.close();
          await serverPeer.close();
          await pair.close();
        });

        await clientPeer.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });
        final newRes =
            await clientPeer.sendRequest('session/new', <String, dynamic>{
          'cwd': repoDir.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{'fm_agent_os/agentHomeDir': botHome.path},
        }) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        // 1. Create a card that hits step limit (2) and pauses at needs_input (STEP_LIMIT_REACHED)
        await clientPeer.sendRequest(
          '_fm_agent_os/board_create',
          <String, dynamic>{
            'sessionId': sessionId,
            'cardId': 'card_pause',
            'title': 'Pause and Continue Card',
            'assigneePersonaId': 'implementer',
            'autoStart': true,
          },
        );

        final coord = server.findService<kanban.KanbanSystemService>()!.boardRegistry.getExisting(
          agentHomeDir: botHome.path,
          targetWorkspaceDir: repoDir.path,
        )!;
        await coord.waitForIdle(timeout: const Duration(seconds: 15));

        final pausedCard = coord.getCard('card_pause')!;
        expect(pausedCard.state, equals(kanban.BoardCardState.needsInput));
        expect(
          pausedCard.pendingInput?.escalationReason,
          equals(kanban.PendingInputPrompt.reasonStepLimitReached),
        );

        // Resume with continueRun: true and NO answerText
        final answerRes = await clientPeer.sendRequest(
          '_fm_agent_os/board_answer_input',
          <String, dynamic>{
            'sessionId': sessionId,
            'cardId': 'card_pause',
            'continueRun': true,
            'wait': true,
          },
        ) as Map<String, dynamic>;
        expect(answerRes['resumed'], isTrue);
        expect(answerRes['waited'], isTrue);
        await coord.waitForIdle(timeout: const Duration(seconds: 15));
        expect(
          coord.getCard('card_pause')!.state,
          equals(kanban.BoardCardState.review),
        );

        // 2. Calling board_answer_input on non-needs_input card returns structured ECONFLICT
        await expectLater(
          () => clientPeer.sendRequest(
            '_fm_agent_os/board_answer_input',
            <String, dynamic>{
              'sessionId': sessionId,
              'cardId': 'card_pause',
              'continueRun': true,
            },
          ),
          throwsA(
            isA<JsonRpcException>()
                .having(
                  (e) => (e.data as Map<String, dynamic>?)?['code'],
                  'data.code',
                  'ECONFLICT',
                )
                .having(
                  (e) => (e.data as Map<String, dynamic>?)?['reason'],
                  'data.reason',
                  'CARD_NOT_AWAITING_INPUT',
                ),
          ),
        );

        // 3. board_run_review on a review card with reviewerPersonaId succeeds and moves to done
        await clientPeer.sendRequest(
          '_fm_agent_os/board_create',
          <String, dynamic>{
            'sessionId': sessionId,
            'cardId': 'card_rev',
            'title': 'Manual Review Card',
            'assigneePersonaId': 'implementer',
            'autoStart': true,
          },
        );
        await coord.waitForIdle(timeout: const Duration(seconds: 15));
        expect(coord.getCard('card_rev')!.state, equals(kanban.BoardCardState.review));

        final reviewRes = await clientPeer.sendRequest(
          '_fm_agent_os/board_run_review',
          <String, dynamic>{
            'sessionId': sessionId,
            'cardId': 'card_rev',
            'reviewerPersonaId': 'reviewer',
            'wait': true,
          },
        ) as Map<String, dynamic>;
        expect(reviewRes['ok'], isTrue);
        expect(reviewRes['waited'], isTrue);
        expect(
          (reviewRes['card'] as Map<String, dynamic>)['state'],
          equals('done'),
        );

        // 4. board_run_review on already-done card fails with ECONFLICT (CARD_NOT_IN_REVIEW)
        await expectLater(
          () => clientPeer.sendRequest(
            '_fm_agent_os/board_run_review',
            <String, dynamic>{
              'sessionId': sessionId,
              'cardId': 'card_rev',
              'reviewerPersonaId': 'reviewer',
            },
          ),
          throwsA(
            isA<JsonRpcException>().having(
              (e) => (e.data as Map<String, dynamic>?)?['code'],
              'data.code',
              'ECONFLICT',
            ),
          ),
        );
      },
    );

    test(
      'session/update emits _meta["fm_agent_os/tool"] for silent tool calls and sys_spawn/sys_wait while preserving allowedUpdateKeys [D-1513]',
      () async {
        final root = createTempTestDir('acp_wp3_tool_meta_');
        final repoDir = initJjRepoAt(
          p.join(root.path, 'repo'),
          initialFiles: const <String, String>{
            'sample.txt': 'needle_value_here\n',
          },
          initialCommit: true,
        );

        var parentCalls = 0;
        final fakeLocal = _ScriptedLlmDriver(
          providerId: LlmProviderId.localOllama,
          handler: (req, callIdx) {
            final allText =
                req.prompt.messages.map((m) => m.content).join('\n');
            if (allText.contains('Explorer') ||
                allText.contains('Inspect sample.txt')) {
              return <LlmStreamEvent>[_doneText('Child done')];
            }
            parentCalls += 1;
            if (parentCalls == 1) {
              // Silent tool call (ZERO agent_message_chunk before tool_call)
              return <LlmStreamEvent>[
                _doneWithTools(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_grep',
                      name: 'sys_grep',
                      arguments: const <String, dynamic>{
                        'pattern': 'needle_value',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (parentCalls == 2) {
              return <LlmStreamEvent>[
                _doneWithTools(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_spawn',
                      name: 'sys_spawn',
                      arguments: const <String, dynamic>{
                        'profile': 'explorer',
                        'task': 'Inspect sample.txt',
                      },
                    ),
                  ],
                ),
              ];
            }
            if (parentCalls == 3) {
              return <LlmStreamEvent>[
                _doneWithTools(
                  <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_wait',
                      name: 'sys_wait',
                      arguments: const <String, dynamic>{},
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              const LlmTextDelta('All tools completed.'),
              _doneText('All tools completed.'),
            ];
          },
        );

        final pair = InMemoryAcpStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              cfg.copyWith(
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: fakeLocal,
                },
              ),
            ),
          ),
        );

        final updates = <Map<String, dynamic>>[];
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onNotification: (method, params) {
            if (method == 'session/update') {
              updates.add(Map<String, dynamic>.from(params['update'] as Map));
            }
          },
          onRequest: (method, params) async {
            if (method == 'session/request_permission') {
              return const <String, dynamic>{
                'outcome': <String, dynamic>{
                  'outcome': 'selected',
                  'optionId': 'allow_once',
                },
              };
            }
            return const <String, dynamic>{};
          },
        );
        addTearDown(() async {
          await server.dispose();
          await clientPeer.close();
          await serverPeer.close();
          await pair.close();
        });

        await clientPeer.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });
        final newRes =
            await clientPeer.sendRequest('session/new', <String, dynamic>{
          'cwd': repoDir.path,
          'mcpServers': const <Object>[],
        }) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        final promptRes = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': const <Map<String, dynamic>>[
              <String, dynamic>{
                'type': 'text',
                'text': 'Run silent grep and spawn child',
              },
            ],
          },
        ) as Map<String, dynamic>;
        expect(promptRes['stopReason'], equals('end_turn'));

        const allowedUpdateKeys = <String>{
          'sessionUpdate',
          'content',
          'toolCallId',
          'title',
          'kind',
          'status',
          'locations',
          'used',
          'size',
          'cost',
          'configOptions',
          'entries',
          '_meta',
        };
        for (final u in updates) {
          for (final key in u.keys) {
            expect(
              allowedUpdateKeys.contains(key),
              isTrue,
              reason: 'Unexpected non-standard root key "$key" on update: $u',
            );
          }
        }

        final toolCalls = updates
            .where((u) => u['sessionUpdate'] == 'tool_call')
            .toList(growable: false);
        final toolUpdates = updates
            .where((u) => u['sessionUpdate'] == 'tool_call_update')
            .toList(growable: false);

        expect(toolCalls.length, greaterThanOrEqualTo(3));
        expect(toolUpdates.length, greaterThanOrEqualTo(3));

        Map<String, dynamic> toolMetaOf(Map<String, dynamic> u) =>
            ((u['_meta'] as Map<String, dynamic>)['fm_agent_os/tool'])
                as Map<String, dynamic>;

        // Verify sys_grep (isSubprocess: false)
        final grepCall = toolCalls
            .firstWhere((u) => toolMetaOf(u)['syscallName'] == 'sys_grep');
        expect(toolMetaOf(grepCall)['isSubprocess'], isFalse);
        expect(
          (grepCall['_meta'] as Map<String, dynamic>)['fm_agent_os/actor'],
          isNotNull,
        );
        final grepDone = toolUpdates
            .firstWhere((u) => toolMetaOf(u)['syscallName'] == 'sys_grep');
        expect(toolMetaOf(grepDone)['isSubprocess'], isFalse);

        // Verify sys_spawn (isSubprocess: true)
        final spawnCall = toolCalls
            .firstWhere((u) => toolMetaOf(u)['syscallName'] == 'sys_spawn');
        expect(toolMetaOf(spawnCall)['isSubprocess'], isTrue);
        final spawnDone = toolUpdates
            .firstWhere((u) => toolMetaOf(u)['syscallName'] == 'sys_spawn');
        expect(toolMetaOf(spawnDone)['isSubprocess'], isTrue);

        // Verify sys_wait (isSubprocess: true)
        final waitCall = toolCalls
            .firstWhere((u) => toolMetaOf(u)['syscallName'] == 'sys_wait');
        expect(toolMetaOf(waitCall)['isSubprocess'], isTrue);
        final waitDone = toolUpdates
            .firstWhere((u) => toolMetaOf(u)['syscallName'] == 'sys_wait');
        expect(toolMetaOf(waitDone)['isSubprocess'], isTrue);
      },
    );
  });
}
