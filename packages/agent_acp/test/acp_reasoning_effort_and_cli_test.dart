import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_acp/src/cli/context_inspect_formatter.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('WP-4 ACP Reasoning Effort & CLI Integration [REQ-05][REQ-06] ([D-1010], [D-1011])',
      () {
    late Directory repoDir;

    ProcessResult runJjIn(Directory dir, List<String> args) {
      return Process.runSync(
        'jj',
        <String>['--no-pager', ...args],
        workingDirectory: dir.path,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
    }

    void initJjRepo(Directory dir) {
      final initRes = runJjIn(dir, <String>['git', 'init', '--colocate']);
      expect(initRes.exitCode, equals(0), reason: '${initRes.stderr}');
      runJjIn(dir, <String>['config', 'set', '--repo', 'user.name', 'WP4 Tester']);
      runJjIn(
        dir,
        <String>['config', 'set', '--repo', 'user.email', 'wp4@example.com'],
      );
      File(p.join(dir.path, 'hello.txt')).writeAsStringSync('hello\n');
      expect(runJjIn(dir, <String>['describe', '-m', 'base']).exitCode, equals(0));
      expect(runJjIn(dir, <String>['new', '-m', 'wip']).exitCode, equals(0));
    }

    setUp(() {
      repoDir = Directory.systemTemp.createTempSync('fm_wp4_acp_effort_');
      initJjRepo(repoDir);
    });

    tearDown(() {
      if (repoDir.existsSync()) {
        repoDir.deleteSync(recursive: true);
      }
    });

    _StreamPair createStreamPair() {
      final c2s = StreamController<List<int>>();
      final s2c = StreamController<List<int>>();
      return _StreamPair(
        clientIn: s2c.stream,
        clientOut: c2s.sink,
        serverIn: c2s.stream,
        serverOut: s2c.sink,
      );
    }

    test(
        'session/new, configOptions (thought_level, dynamic default label, root purity), '
        'Mode A snapshot guard, model switch preservation, and _meta single-turn override',
        () async {
      final observedRequests = <LlmChatRequest>[];
      final fakeDriver = _RecordingLlmDriver(
        providerId: LlmProviderId.localOllama,
        onRequest: (req) {
          observedRequests.add(req);
          return <LlmStreamEvent>[
            const LlmTextDelta('ok'),
            LlmDoneEvent(
              LlmChatResponse(
                content: 'ok',
                usage: const LlmUsageTelemetry(
                  promptTokens: 10,
                  completionTokens: 2,
                  cachedTokens: 0,
                  durationMs: 5,
                ),
              ),
            ),
          ];
        },
      );

      final pair = createStreamPair();
      final serverPeer = JsonRpcPeer(
        input: pair.serverIn,
        output: pair.serverOut,
      );
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          startupModel: 'local-ollama/qwen3.8:27b',
          startupReasoningEffort: 'high',
          bootstrapFactory: (cfg) {
            expect(cfg.startupReasoningEffort, equals('high'));
            return KernelBootstrap.create(
              _cloneBootstrapWithDrivers(
                cfg,
                <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: fakeDriver,
                },
              ),
            );
          },
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
      );

      await clientPeer.sendRequest('initialize', const <String, dynamic>{
        'protocolVersion': 1,
      });

      // 1. session/new exposes reasoning_effort option with category: thought_level & root purity
      final newRes = await clientPeer.sendRequest('session/new', <String, dynamic>{
        'cwd': repoDir.path,
        'mcpServers': const <Object>[],
      }) as Map<String, dynamic>;
      expect(
        newRes.keys.toSet(),
        equals(const <String>{'sessionId', 'configOptions', '_meta'}),
      );
      final sessionId = newRes['sessionId'] as String;
      final configOptions =
          (newRes['configOptions'] as List<dynamic>).cast<Map<String, dynamic>>();
      final effortOpt =
          configOptions.firstWhere((o) => o['id'] == 'reasoning_effort');

      expect(effortOpt['category'], equals('thought_level'));
      expect(effortOpt['type'], equals('select'));
      expect(effortOpt['currentValue'], equals('default'));
      expect(
        effortOpt.keys.toSet(),
        equals(const <String>{
          'id',
          'name',
          'description',
          'category',
          'type',
          'currentValue',
          'options',
        }),
      );
      final choices =
          (effortOpt['options'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(choices.length, equals(8));
      expect(choices.first['value'], equals('default'));
      expect(choices.first['name'], equals('Default (CLI: high)'));

      // 2. status reflects selected='default', effective='high', layer='cli_explicit'
      final statusInitial =
          await clientPeer.sendRequest('_fm_agent_os/status', <String, dynamic>{
        'sessionId': sessionId,
      }) as Map<String, dynamic>;
      expect(statusInitial['selectedReasoningEffort'], equals('default'));
      expect(statusInitial['reasoningEffort'], equals('high'));
      expect(statusInitial['reasoningEffortLayer'], equals('cli_explicit'));

      // 3. set_config_option(reasoning_effort -> xhigh) updates currentValue WITHOUT polluting Mode A repo
      final setRes = await clientPeer.sendRequest(
        'session/set_config_option',
        <String, dynamic>{
          'sessionId': sessionId,
          'configId': 'reasoning_effort',
          'value': 'xhigh',
        },
      ) as Map<String, dynamic>;
      expect(setRes.keys.toSet(), equals(const <String>{'configOptions'}));
      final updatedOpts =
          (setRes['configOptions'] as List<dynamic>).cast<Map<String, dynamic>>();
      final updatedEffort =
          updatedOpts.firstWhere((o) => o['id'] == 'reasoning_effort');
      expect(updatedEffort['currentValue'], equals('xhigh'));
      expect(
        Directory(p.join(repoDir.path, '.agent_os', 'sessions')).existsSync(),
        isFalse,
        reason: 'Mode A must not create .agent_os/sessions/ on set_config_option',
      );

      // 4. Invalid set_config_option value -> -32602 with 0 side effects
      await expectLater(
        clientPeer.sendRequest('session/set_config_option', <String, dynamic>{
          'sessionId': sessionId,
          'configId': 'reasoning_effort',
          'value': 'turbo',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );
      final statusAfterInvalid =
          await clientPeer.sendRequest('_fm_agent_os/status', <String, dynamic>{
        'sessionId': sessionId,
      }) as Map<String, dynamic>;
      expect(statusAfterInvalid['selectedReasoningEffort'], equals('xhigh'));

      // 5. Model switch preserves abstract effort value ('xhigh') (B-02) & Mode A still clean
      final modelSwitchRes = await clientPeer.sendRequest(
        'session/set_config_option',
        <String, dynamic>{
          'sessionId': sessionId,
          'configId': 'model',
          'value': 'local-ollama/gemma4:12b',
        },
      ) as Map<String, dynamic>;
      final afterSwitchOpts = (modelSwitchRes['configOptions'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      expect(
        afterSwitchOpts.firstWhere((o) => o['id'] == 'model')['currentValue'],
        equals('local-ollama/gemma4:12b'),
      );
      expect(
        afterSwitchOpts
            .firstWhere((o) => o['id'] == 'reasoning_effort')['currentValue'],
        equals('xhigh'),
      );
      expect(
        Directory(p.join(repoDir.path, '.agent_os', 'sessions')).existsSync(),
        isFalse,
      );

      // 6. _meta single-turn override ('max') applies to 1 turn only and does not mutate session
      final overrideTurn = await clientPeer.sendRequest(
        'session/prompt',
        <String, dynamic>{
          'sessionId': sessionId,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 1'},
          ],
          '_meta': const <String, dynamic>{
            'fm_agent_os/reasoningEffortOverride': 'max',
          },
        },
      ) as Map<String, dynamic>;
      expect(overrideTurn['stopReason'], equals('end_turn'));
      expect(observedRequests.last.reasoningEffort, equals(ReasoningEffort.max));
      final summary1 = (overrideTurn['_meta']
          as Map<String, dynamic>)['fm_agent_os/turnSummary'] as Map<String, dynamic>;
      expect(summary1['reasoningEffort'], equals('max'));

      // Next turn without override reverts to session-selected 'xhigh'
      final normalTurn = await clientPeer.sendRequest(
        'session/prompt',
        <String, dynamic>{
          'sessionId': sessionId,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 2'},
          ],
        },
      ) as Map<String, dynamic>;
      expect(observedRequests.last.reasoningEffort, equals(ReasoningEffort.xhigh));
      final summary2 = (normalTurn['_meta']
          as Map<String, dynamic>)['fm_agent_os/turnSummary'] as Map<String, dynamic>;
      expect(summary2['reasoningEffort'], equals('xhigh'));

      // 7. _meta 'default' override suppresses session/CLI effort for that single turn
      final defaultOverrideTurn = await clientPeer.sendRequest(
        'session/prompt',
        <String, dynamic>{
          'sessionId': sessionId,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 3'},
          ],
          '_meta': const <String, dynamic>{
            'fm_agent_os/reasoningEffortOverride': 'default',
          },
        },
      ) as Map<String, dynamic>;
      expect(observedRequests.last.reasoningEffort, isNull);
      final summary3 = (defaultOverrideTurn['_meta']
          as Map<String, dynamic>)['fm_agent_os/turnSummary'] as Map<String, dynamic>;
      expect(summary3['reasoningEffort'], isNull);

      // 8. Invalid _meta reasoningEffortOverride -> -32602 with 0 LLM calls
      final countBeforeInvalidMeta = observedRequests.length;
      await expectLater(
        clientPeer.sendRequest('session/prompt', <String, dynamic>{
          'sessionId': sessionId,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn bad'},
          ],
          '_meta': const <String, dynamic>{
            'fm_agent_os/reasoningEffortOverride': 'invalid_level',
          },
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );
      expect(observedRequests.length, equals(countBeforeInvalidMeta));

      // 9. Resetting session effort to 'default' keeps currentValue == 'default' (does not roll back to 'high')
      final resetRes = await clientPeer.sendRequest(
        'session/set_config_option',
        <String, dynamic>{
          'sessionId': sessionId,
          'configId': 'reasoning_effort',
          'value': 'default',
        },
      ) as Map<String, dynamic>;
      final resetOpts = (resetRes['configOptions'] as List<dynamic>)
          .cast<Map<String, dynamic>>();
      final resetEffort =
          resetOpts.firstWhere((o) => o['id'] == 'reasoning_effort');
      expect(resetEffort['currentValue'], equals('default'));
      final resetStatus =
          await clientPeer.sendRequest('_fm_agent_os/status', <String, dynamic>{
        'sessionId': sessionId,
      }) as Map<String, dynamic>;
      expect(resetStatus['selectedReasoningEffort'], equals('default'));
      expect(resetStatus['reasoningEffort'], equals('high'));
      expect(resetStatus['reasoningEffortLayer'], equals('cli_explicit'));
    });

    test(
        'boundTask.assignedReasoningEffort fallback, _onStackUpdate 0-side-effect validation, '
        '_onBoardCreate, _onContextInspect, and Bot Mode snapshot + persona + session_resume',
        () async {
      final botHome = Directory.systemTemp.createTempSync('fm_wp4_bot_home_');
      addTearDown(() {
        if (botHome.existsSync()) {
          botHome.deleteSync(recursive: true);
        }
      });
      initJjRepo(botHome);
      File(p.join(botHome.path, 'SOUL.md')).writeAsStringSync(
        '---\n'
        'displayName: Effort Bot\n'
        'preferredModel: local-ollama/qwen3.8:27b\n'
        'preferredReasoningEffort: medium\n'
        '---\n'
        '# Soul\n',
      );
      File(p.join(botHome.path, 'AGENTS.md')).writeAsStringSync('# Agents\n');
      runJjIn(botHome, <String>['describe', '-m', 'persona']);
      runJjIn(botHome, <String>['new', '-m', 'wip']);

      final observedEfforts = <ReasoningEffort?>[];
      var suspendNextTurn = false;
      final fakeDriver = _RecordingLlmDriver(
        providerId: LlmProviderId.localOllama,
        onRequest: (req) {
          observedEfforts.add(req.reasoningEffort);
          if (suspendNextTurn) {
            suspendNextTurn = false;
            final call = LlmToolCallSpec(
              id: 'call_ask_1',
              name: 'sys_request_input',
              arguments: const <String, dynamic>{
                'question': 'Need confirmation?',
                'contextSummary': 'waiting for answer',
              },
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(call),
              LlmDoneEvent(
                LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[call],
                  usage: const LlmUsageTelemetry(
                    promptTokens: 10,
                    completionTokens: 2,
                    cachedTokens: 0,
                    durationMs: 5,
                  ),
                ),
              ),
            ];
          }
          return <LlmStreamEvent>[
            const LlmTextDelta('done'),
            LlmDoneEvent(
              LlmChatResponse(
                content: 'done',
                usage: const LlmUsageTelemetry(
                  promptTokens: 10,
                  completionTokens: 2,
                  cachedTokens: 0,
                  durationMs: 5,
                ),
              ),
            ),
          ];
        },
      );

      final pair = createStreamPair();
      final serverPeer = JsonRpcPeer(
        input: pair.serverIn,
        output: pair.serverOut,
      );
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            _cloneBootstrapWithDrivers(
              cfg,
              <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: fakeDriver,
              },
            ),
          ),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
      );
      await clientPeer.sendRequest('initialize', const <String, dynamic>{
        'protocolVersion': 1,
      });

      final newRes = await clientPeer.sendRequest('session/new', <String, dynamic>{
        'cwd': repoDir.path,
        'mcpServers': const <Object>[],
        '_meta': <String, dynamic>{
          'fm_agent_os/agentHomeDir': botHome.path,
        },
      }) as Map<String, dynamic>;
      final sessionId = newRes['sessionId'] as String;
      final effortOpt = ((newRes['configOptions'] as List<dynamic>)
              .cast<Map<String, dynamic>>())
          .firstWhere((o) => o['id'] == 'reasoning_effort');
      final choices =
          (effortOpt['options'] as List<dynamic>).cast<Map<String, dynamic>>();
      expect(choices.first['name'], equals('Default (Persona: medium)'));

      // Bot Mode set_config_option DOES persist snapshot under botHome/.agent_os/sessions/
      await clientPeer.sendRequest('session/set_config_option', <String, dynamic>{
        'sessionId': sessionId,
        'configId': 'reasoning_effort',
        'value': 'low',
      });
      final sessionsDir = Directory(p.join(botHome.path, '.agent_os', 'sessions'));
      expect(sessionsDir.existsSync(), isTrue);

      // _fm_agent_os/stack_create with reasoningEffort + _onStackUpdate 0-side-effect validation
      final createdTask = await clientPeer.sendRequest(
        '_fm_agent_os/stack_create',
        <String, dynamic>{
          'sessionId': sessionId,
          'taskId': 't_effort',
          'title': 'Initial Title',
          'model': 'local-ollama/qwen3.8:27b',
          'reasoningEffort': 'high',
        },
      ) as Map<String, dynamic>;
      final taskJson = createdTask['task'] as Map<String, dynamic>;
      expect(taskJson['assignedReasoningEffort'], equals('high'));

      // Failing _onStackUpdate must NOT mutate earlier fields (model / title / state)
      await expectLater(
        clientPeer.sendRequest('_fm_agent_os/stack_update', <String, dynamic>{
          'sessionId': sessionId,
          'taskId': 't_effort',
          'model': 'local-ollama/gemma4:12b',
          'title': 'Mutated Title',
          'reasoningEffort': 'invalid_effort',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );
      final listAfterFailedUpdate = await clientPeer.sendRequest(
        '_fm_agent_os/stack_list',
        <String, dynamic>{'sessionId': sessionId},
      ) as Map<String, dynamic>;
      final taskAfterFail = ((listAfterFailedUpdate['tasks'] as List<dynamic>)
              .cast<Map<String, dynamic>>())
          .firstWhere((t) => t['taskId'] == 't_effort');
      expect(taskAfterFail['assignedModel'], equals('local-ollama/qwen3.8:27b'));
      expect(taskAfterFail['title'], equals('Initial Title'));
      expect(taskAfterFail['assignedReasoningEffort'], equals('high'));

      // session/prompt bound to task uses boundTask.assignedReasoningEffort ('high') over session ('low')
      await clientPeer.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': sessionId,
        'prompt': const <Map<String, dynamic>>[
          <String, dynamic>{'type': 'text', 'text': 'run task'},
        ],
        '_meta': const <String, dynamic>{
          'fm_agent_os/taskId': 't_effort',
        },
      });
      expect(observedEfforts.last, equals(ReasoningEffort.high));

      // _meta override ('minimal') takes precedence over boundTask.assignedReasoningEffort ('high')
      await clientPeer.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': sessionId,
        'prompt': const <Map<String, dynamic>>[
          <String, dynamic>{'type': 'text', 'text': 'run task override'},
        ],
        '_meta': const <String, dynamic>{
          'fm_agent_os/taskId': 't_effort',
          'fm_agent_os/reasoningEffortOverride': 'minimal',
        },
      });
      expect(observedEfforts.last, equals(ReasoningEffort.minimal));

      // _onStackUpdate with 'default' clears assignedReasoningEffort to null
      final clearedRes = await clientPeer.sendRequest(
        '_fm_agent_os/stack_update',
        <String, dynamic>{
          'sessionId': sessionId,
          'taskId': 't_effort',
          'reasoningEffort': 'default',
        },
      ) as Map<String, dynamic>;
      expect(
        (clearedRes['task'] as Map<String, dynamic>)['assignedReasoningEffort'],
        isNull,
      );

      // _fm_agent_os/board_create accepts assignedReasoningEffort & rejects invalid
      final boardCardRes = await clientPeer.sendRequest(
        '_fm_agent_os/board_create',
        <String, dynamic>{
          'sessionId': sessionId,
          'cardId': 'c_effort',
          'title': 'Card with effort',
          'assignedReasoningEffort': 'xhigh',
        },
      ) as Map<String, dynamic>;
      expect(
        (boardCardRes['card'] as Map<String, dynamic>)['assignedReasoningEffort'],
        equals('xhigh'),
      );
      await expectLater(
        clientPeer.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
          'sessionId': sessionId,
          'title': 'Bad Card',
          'assignedReasoningEffort': 'bogus',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );

      // _fm_agent_os/context_inspect includes reasoningEffortResolution & rejects invalid override
      final inspectRes = await clientPeer.sendRequest(
        '_fm_agent_os/context_inspect',
        <String, dynamic>{
          'sessionId': sessionId,
          'reasoningEffortOverride': 'xhigh',
        },
      ) as Map<String, dynamic>;
      final effortResMap =
          inspectRes['reasoningEffortResolution'] as Map<String, dynamic>;
      expect(effortResMap['requestedEffort'], equals('xhigh'));
      expect(effortResMap['selectedLayer'], equals('turn_override'));
      await expectLater(
        clientPeer.sendRequest('_fm_agent_os/context_inspect', <String, dynamic>{
          'sessionId': sessionId,
          'reasoningEffortOverride': 'bogus',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );

      // _fm_agent_os/persona_list & persona_inspect expose preferredReasoningEffort & resolution
      final personaListRes = await clientPeer.sendRequest(
        '_fm_agent_os/persona_list',
        <String, dynamic>{'agentHomeDir': botHome.path},
      ) as Map<String, dynamic>;
      final defaultPersona = ((personaListRes['personas'] as List<dynamic>)
              .cast<Map<String, dynamic>>())
          .firstWhere((entry) => entry['personaId'] == 'default');
      expect(defaultPersona['preferredReasoningEffort'], equals('medium'));
      expect(defaultPersona['effectiveReasoningEffort'], equals('medium'));

      final personaInspectRes = await clientPeer.sendRequest(
        '_fm_agent_os/persona_inspect',
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'personaId': 'default',
        },
      ) as Map<String, dynamic>;
      expect(
        (personaInspectRes['reasoningEffortResolution']
            as Map<String, dynamic>)['requestedEffort'],
        equals('medium'),
      );

      // _fm_agent_os/session_resume validates & forwards reasoningEffortOverride
      suspendNextTurn = true;
      final suspRes = await clientPeer.sendRequest(
        'session/prompt',
        <String, dynamic>{
          'sessionId': sessionId,
          'prompt': const <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'ask me'},
          ],
        },
      ) as Map<String, dynamic>;
      final suspSummary = (suspRes['_meta']
          as Map<String, dynamic>)['fm_agent_os/turnSummary'] as Map<String, dynamic>;
      expect(suspSummary['suspended'], isTrue);

      await expectLater(
        clientPeer.sendRequest('_fm_agent_os/session_resume', <String, dynamic>{
          'sessionId': sessionId,
          'answerText': 'yes',
          'reasoningEffortOverride': 'bad_effort',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams),
        ),
      );

      final resumeRes = await clientPeer.sendRequest(
        '_fm_agent_os/session_resume',
        <String, dynamic>{
          'sessionId': sessionId,
          'answerText': 'yes',
          'reasoningEffortOverride': 'max',
        },
      ) as Map<String, dynamic>;
      expect(resumeRes['stopReason'], equals('end_turn'));
      expect(observedEfforts.last, equals(ReasoningEffort.max));
      final resumeSummary = (resumeRes['_meta']
          as Map<String, dynamic>)['fm_agent_os/turnSummary'] as Map<String, dynamic>;
      expect(resumeSummary['reasoningEffort'], equals('max'));
    });

    test(
        'agent_os_daemon --reasoning-effort invalid exits 64 with 0-byte stdout & non-empty stderr (E3-3)',
        () async {
      final daemonScript = p.normalize(
        p.join(
          Directory.current.path,
          'packages',
          'agent_acp',
          'bin',
          'agent_os_daemon.dart',
        ),
      );
      final invalidRes = await Process.run(
        Platform.resolvedExecutable,
        <String>['run', daemonScript, '--reasoning-effort', 'invalid_level'],
        workingDirectory: repoDir.path,
        runInShell: false,
      );
      expect(invalidRes.exitCode, equals(64));
      expect(invalidRes.stdout as String, isEmpty);
      expect(invalidRes.stderr as String, contains('--reasoning-effort'));

      final helpRes = await Process.run(
        Platform.resolvedExecutable,
        <String>['run', daemonScript, '--help'],
        workingDirectory: repoDir.path,
        runInShell: false,
      );
      expect(helpRes.exitCode, equals(0));
      expect(helpRes.stdout as String, isEmpty);
      expect(helpRes.stderr as String, contains('--reasoning-effort'));
    });

    test(
        'AcpCliRunner (--reasoning-effort, resolveDaemonLaunch, context inspect text/JSON, '
        'and batch /effort, /status, /context, /help over real daemon)',
        () async {
      // 1. resolveDaemonLaunch forwards --reasoning-effort
      final spec = AcpCliRunner.resolveDaemonLaunch(
        reasoningEffort: 'high',
      );
      expect(spec, isNotNull);
      expect(
        spec!.arguments,
        containsAllInOrder(<String>['--reasoning-effort', 'high']),
      );

      // 2. Invalid --reasoning-effort on main CLI & context inspect exits 64
      final errBuf1 = StringBuffer();
      final badMainCode = await AcpCliRunner(
        out: StringBuffer(),
        err: errBuf1,
        useAnsiColor: false,
        stdinHasTerminal: false,
      ).run(<String>['--cwd', repoDir.path, '--reasoning-effort', 'ultra']);
      expect(badMainCode, equals(64));
      expect(errBuf1.toString(), contains('--reasoning-effort'));

      final errBuf2 = StringBuffer();
      final badInspectCode = await AcpCliRunner(
        out: StringBuffer(),
        err: errBuf2,
        useAnsiColor: false,
        stdinHasTerminal: false,
      ).run(<String>[
        'context',
        'inspect',
        '--cwd',
        repoDir.path,
        '--reasoning-effort',
        'ultra',
      ]);
      expect(badInspectCode, equals(64));
      expect(errBuf2.toString(), contains('--reasoning-effort'));

      // 3. Offline context inspect text & JSON formatting
      final textOut = StringBuffer();
      final textCode = await AcpCliRunner(
        out: textOut,
        err: StringBuffer(),
        useAnsiColor: false,
        stdinHasTerminal: false,
      ).run(<String>[
        'context',
        'inspect',
        '--cwd',
        repoDir.path,
        '--model',
        'local-ollama/qwen3.8:27b',
        '--reasoning-effort',
        'high',
      ]);
      expect(textCode, equals(0));
      expect(textOut.toString(), contains('--- Reasoning Effort ---'));
      expect(textOut.toString(), contains('Requested      : high'));
      expect(textOut.toString(), contains('Selected Layer : cli_explicit'));

      final jsonOut = StringBuffer();
      final jsonCode = await AcpCliRunner(
        out: jsonOut,
        err: StringBuffer(),
        useAnsiColor: false,
        stdinHasTerminal: false,
      ).run(<String>[
        'context',
        'inspect',
        '--cwd',
        repoDir.path,
        '--model',
        'local-ollama/qwen3.8:27b',
        '--reasoning-effort',
        'high',
        '--json',
      ]);
      expect(jsonCode, equals(0));
      final decoded = jsonDecode(jsonOut.toString()) as Map<String, dynamic>;
      final effortJson =
          decoded['reasoningEffortResolution'] as Map<String, dynamic>;
      expect(effortJson['requestedEffort'], equals('high'));
      expect(effortJson['selectedLayer'], equals('cli_explicit'));

      // Formatter direct check for Persona Manifest Preferred Effort
      final formattedWithPersona = ContextInspectFormatter.formatText(
        <String, dynamic>{
          ...decoded,
          'personaManifest': const <String, dynamic>{
            'displayName': 'Test Persona',
            'preferredModel': 'local-ollama/qwen3.8:27b',
            'preferredReasoningEffort': 'medium',
          },
        },
      );
      expect(formattedWithPersona, contains('Preferred Effort: medium'));

      // 4. End-to-end batch commands over live source daemon: /effort, /status, /context, /help
      final daemonScript = p.normalize(
        p.join(
          Directory.current.path,
          'packages',
          'agent_acp',
          'bin',
          'agent_os_daemon.dart',
        ),
      );
      final batchOut = StringBuffer();
      final batchErr = StringBuffer();
      final batchCode = await AcpCliRunner(
        out: batchOut,
        err: batchErr,
        stdinStream: const Stream<List<int>>.empty(),
        useAnsiColor: false,
        stdinHasTerminal: false,
        daemonLaunchOverride: (resolved) {
          final forwarded = resolved.arguments.length >= 2 &&
                  resolved.arguments.first == 'run'
              ? resolved.arguments.sublist(2)
              : resolved.arguments;
          return DaemonLaunchSpec(
            executable: Platform.resolvedExecutable,
            arguments: <String>['run', daemonScript, ...forwarded],
          );
        },
      ).run(<String>[
        '--cwd',
        repoDir.path,
        '--model',
        'local-ollama/qwen3.8:27b',
        '--reasoning-effort',
        'high',
        '--permission-policy',
        'allow_once',
        '--batch-commands',
        '/help\n/effort\n/effort xhigh\n/status\n/effort default\n/effort bad_val\n/context\n/quit',
      ]);
      expect(batchCode, equals(0), reason: 'stderr:\n$batchErr');
      final outStr = batchOut.toString();
      expect(outStr, contains('/effort [<level|default>]'));
      expect(
        outStr,
        contains('Selected reasoning effort: default | Effective: high (cli_explicit)'),
      );
      expect(outStr, contains('[Reasoning Effort] Switched to xhigh'));
      expect(outStr, contains('effort=xhigh(effective=xhigh, layer=session_selected)'));
      expect(
        outStr,
        contains('[Reasoning Effort] Switched to default (Default (CLI: high))'),
      );
      expect(outStr, contains('[Reasoning Effort Error] (-32602)'));
      expect(outStr, contains('--- Reasoning Effort ---'));
    });
  });
}

class _StreamPair {
  const _StreamPair({
    required this.clientIn,
    required this.clientOut,
    required this.serverIn,
    required this.serverOut,
  });

  final Stream<List<int>> clientIn;
  final StreamSink<List<int>> clientOut;
  final Stream<List<int>> serverIn;
  final StreamSink<List<int>> serverOut;

  Future<void> close() async {
    await clientOut.close();
    await serverOut.close();
  }
}

KernelBootstrapConfig _cloneBootstrapWithDrivers(
  KernelBootstrapConfig cfg,
  Map<LlmProviderId, LlmDriver> drivers,
) {
  return KernelBootstrapConfig(
    workspaceHostRoot: cfg.workspaceHostRoot,
    agentHomeDir: cfg.agentHomeDir,
    personaId: cfg.personaId,
    executionRoots: cfg.executionRoots,
    runPhaseOverride: cfg.runPhaseOverride,
    sessionId: cfg.sessionId,
    sessionUuid: cfg.sessionUuid,
    startupModel: cfg.startupModel,
    startupFallbackModel: cfg.startupFallbackModel,
    startupReasoningEffort: cfg.startupReasoningEffort,
    systemInstruction: cfg.systemInstruction,
    approvalHandler: cfg.approvalHandler,
    hooks: cfg.hooks,
    llmDrivers: drivers,
    modelPolicy: cfg.modelPolicy,
    execPolicy: cfg.execPolicy,
    quota: cfg.quota,
    enableStage2Multiprocess: cfg.enableStage2Multiprocess,
    enableStage3Team: cfg.enableStage3Team,
    enableStructuredStopSyscalls: cfg.enableStructuredStopSyscalls,
    maxContextTokens: cfg.maxContextTokens,
    mcpServers: cfg.mcpServers,
    stackedTaskManager: cfg.stackedTaskManager,
    boardCoordinator: cfg.boardCoordinator,
    onTeamEvent: cfg.onTeamEvent,
    maxStepsPerTurn: cfg.maxStepsPerTurn,
    jjExecutable: cfg.jjExecutable,
    skillsDirs: cfg.skillsDirs,
    skillsDirEnv: cfg.skillsDirEnv,
    repoLockRegistry: cfg.repoLockRegistry,
    providerExecutionQueue: cfg.providerExecutionQueue,
    clock: cfg.clock,
    contextReloadIdleThreshold: cfg.contextReloadIdleThreshold,
    onPagingReport: cfg.onPagingReport,
    onLlmStreamEvent: cfg.onLlmStreamEvent,
  );
}

class _RecordingLlmDriver implements LlmDriver {
  _RecordingLlmDriver({
    required this.providerId,
    required this.onRequest,
  });

  @override
  final LlmProviderId providerId;

  final List<LlmStreamEvent> Function(LlmChatRequest request) onRequest;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    for (final event in onRequest(request)) {
      yield event;
    }
  }
}
