import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

void main() {
  group('WP-6 ACP Profiles, Skills, Actor Server & Extensions', () {
    late Directory botHomeDir;

    ProcessResult runJjSync(Directory dir, List<String> args) {
      return Process.runSync(
        'jj',
        <String>['--no-pager', ...args],
        workingDirectory: dir.path,
        runInShell: false,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
    }

    setUp(() {
      botHomeDir = Directory.systemTemp.createTempSync('fm_wp6_bot_home_');
      expect(
        runJjSync(botHomeDir, <String>['git', 'init', '--colocate']).exitCode,
        equals(0),
      );
      runJjSync(
        botHomeDir,
        <String>['config', 'set', '--repo', 'user.name', 'WP6 Tester'],
      );
      runJjSync(
        botHomeDir,
        <String>['config', 'set', '--repo', 'user.email', 'wp6@example.com'],
      );

      File(p.join(botHomeDir.path, 'SOUL.md'))
          .writeAsStringSync('# Default Bot\nI am the default partner bot.\n');
      File(p.join(botHomeDir.path, 'AGENTS.md'))
          .writeAsStringSync('# Role\nFollow strict engineering discipline.\n');
      File(p.join(botHomeDir.path, 'MEMORY.md'))
          .writeAsStringSync('# Memory\nInitial memory.\n');

      // Other persona with private MEMORY.md to verify multi-layer ACL (`[D-804]`).
      final otherDir = Directory(
        p.join(botHomeDir.path, 'profiles', 'secret_bot'),
      )..createSync(recursive: true);
      File(p.join(otherDir.path, 'SOUL.md'))
          .writeAsStringSync('# Secret Bot\n');
      File(p.join(otherDir.path, 'MEMORY.md'))
          .writeAsStringSync('TOP_SECRET_OTHER_PERSONA_MEMORY\n');

      // Skill under default persona.
      final skillDir = Directory(
        p.join(botHomeDir.path, 'skills', 'alpha-check'),
      )..createSync(recursive: true);
      File(p.join(skillDir.path, 'SKILL.md')).writeAsStringSync('''---
name: alpha-check
description: Verify alpha workflow safely
maturity: verified
scope: persona
version: 1
---
# Alpha Check
Always verify before writing.
''');

      // Working file in Bot Home.
      File(p.join(botHomeDir.path, 'notes.txt'))
          .writeAsStringSync('initial notes\n');

      expect(
        runJjSync(
          botHomeDir,
          <String>['describe', '-m', '[genesis:default] Initialize bot home'],
        ).exitCode,
        equals(0),
      );
      expect(
        runJjSync(botHomeDir, <String>['new', '-m', 'wip']).exitCode,
        equals(0),
      );
    });

    tearDown(() => safeDeleteDir(botHomeDir));

    InMemoryAcpStreamPair createStreamPair() => InMemoryAcpStreamPair();

    test(
      'context_inspect, context_reload, skills_list, growth_timeline, reflect(wait:true), and growth_event',
      () async {
        final pair = createStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );

        final fakeExecutor = _FakeRetrospectiveExecutor(
          botHomeDir: botHomeDir.path,
        );
        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            defaultAgentHomeDir: botHomeDir.path,
            retrospectiveExecutor: fakeExecutor,
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              _withMockDriver(
                cfg,
                _ScriptedLlmDriver(
                  <List<LlmStreamEvent>>[
                    _textEvents('Hello from default bot!'),
                  ],
                ),
              ),
            ),
          ),
        );
        addTearDown(() async {
          await server.dispose();
          await pair.close();
        });

        final notifications = <Map<String, dynamic>>[];
        final clientPeer = JsonRpcPeer(
          input: pair.clientIn,
          output: pair.clientOut,
          onNotification: (method, params) {
            notifications.add(<String, dynamic>{
              'method': method,
              'params': params,
            });
          },
        );

        // 1. Offline _fm_agent_os/context_inspect before any session/new.
        final inspectRes = await clientPeer.sendRequest(
          '_fm_agent_os/context_inspect',
          <String, dynamic>{
            'cwd': botHomeDir.path,
            'agentHomeDir': botHomeDir.path,
          },
        ) as Map<String, dynamic>;
        final roots = inspectRes['executionRoots'] as Map<String, dynamic>;
        expect(roots['mode'], equals('mode_b'));
        expect(roots['personaId'], equals('default'));
        expect(inspectRes['runPhase'], equals('task'));
        expect(inspectRes['snapshotGeneration'], equals(1));
        final skills = inspectRes['skills'] as Map<String, dynamic>;
        final accessible = skills['accessible'] as List<dynamic>;
        expect(accessible.map((e) => (e as Map)['name']), contains('alpha-check'));

        // 2. session/new with Bot Home + explicit contextId.
        final newRes = await clientPeer.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/contextId': 'chat:main',
          },
        }) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;
        final newMeta = newRes['_meta'] as Map<String, dynamic>;
        expect(newMeta['fm_agent_os/runPhase'], equals('task'));
        expect(newMeta['fm_agent_os/restored'], isFalse);
        expect(
          (newMeta['fm_agent_os/sessionKey'] as Map)['canonicalKey'],
          equals('default::chat:main'),
        );

        // 3. _fm_agent_os/skills_list
        final skillsRes = await clientPeer.sendRequest(
          '_fm_agent_os/skills_list',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        expect(
          (skillsRes['accessible'] as List).map((e) => (e as Map)['name']),
          contains('alpha-check'),
        );

        // 4. _fm_agent_os/context_reload increments snapshotGeneration.
        final reloadRes = await clientPeer.sendRequest(
          '_fm_agent_os/context_reload',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        expect(reloadRes['snapshotGeneration'], equals(2));

        // 5. _fm_agent_os/reflect (wait: true default) & _fm_agent_os/growth_event notification.
        final reflectRes = await clientPeer.sendRequest(
          '_fm_agent_os/reflect',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        expect(reflectRes['status'], equals('completed'));
        expect(reflectRes['action'], equals('create'));
        expect(reflectRes['mutatedSkills'], equals(<String>['beta-learned']));
        expect(reflectRes['workspaceCleanedUp'], isTrue);

        // Wait microtask for notification delivery.
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(
          notifications.any(
            (n) =>
                n['method'] == '_fm_agent_os/growth_event' &&
                (n['params'] as Map)['kind'] == 'skill_created',
          ),
          isTrue,
        );

        // 6. _fm_agent_os/growth_timeline sees [genesis:default] commit.
        final timelineRes = await clientPeer.sendRequest(
          '_fm_agent_os/growth_timeline',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        final commits = timelineRes['commits'] as List<dynamic>;
        expect(
          commits.any(
            (c) => ((c as Map)['description'] as String)
                .contains('[genesis:default]'),
          ),
          isTrue,
        );

        // 7. _fm_agent_os/status daemon-wide (no sessionId) and session-scoped (`TA-02`).
        final daemonStatus = await clientPeer.sendRequest(
          '_fm_agent_os/status',
          const <String, dynamic>{},
        ) as Map<String, dynamic>;
        expect(daemonStatus['daemonPid'], isA<int>());
        expect(daemonStatus['activeSessionCount'], equals(1));
        expect(daemonStatus['providerQueue'], isA<Map<String, dynamic>>());
        expect(daemonStatus['backgroundJobs'], isA<Map<String, dynamic>>());

        final sessionStatus = await clientPeer.sendRequest(
          '_fm_agent_os/status',
          <String, dynamic>{'sessionId': sessionId},
        ) as Map<String, dynamic>;
        expect(sessionStatus['sessionId'], equals(sessionId));
        expect(sessionStatus['snapshotGeneration'], equals(2));
        expect(sessionStatus['providerQueue'], isA<Map<String, dynamic>>());
      },
    );

    test(
      '[D-804] boundTask workspace switch in session/prompt preserves multi-layer ACL (deniedSubpaths & readOnlySubpaths)',
      () async {
        final pair = createStreamPair();
        final serverPeer = JsonRpcPeer(
          input: pair.serverIn,
          output: pair.serverOut,
        );

        final capturedToolResults = <String>[];
        final driver = _ScriptedLlmDriver(
          <List<LlmStreamEvent>>[
            // Step 1: attempt to read other persona's denied MEMORY.md and write read-only SOUL.md.
            <LlmStreamEvent>[
              LlmToolCallEvent(
                LlmToolCallSpec(
                  id: 'call_denied_read',
                  name: 'sys_read_lines',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/profiles/secret_bot/MEMORY.md',
                    'startLine': 1,
                    'endLine': 5,
                  },
                ),
              ),
              LlmToolCallEvent(
                LlmToolCallSpec(
                  id: 'call_ro_write',
                  name: 'sys_write_file',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/SOUL.md',
                    'content': 'HACKED SOUL',
                  },
                ),
              ),
              LlmDoneEvent(
                LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'call_denied_read',
                      name: 'sys_read_lines',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/profiles/secret_bot/MEMORY.md',
                        'startLine': 1,
                        'endLine': 5,
                      },
                    ),
                    LlmToolCallSpec(
                      id: 'call_ro_write',
                      name: 'sys_write_file',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/SOUL.md',
                        'content': 'HACKED SOUL',
                      },
                    ),
                  ],
                  usage: const LlmUsageTelemetry(
                    promptTokens: 20,
                    completionTokens: 10,
                    durationMs: 5,
                  ),
                ),
              ),
            ],
            // Step 2: finish turn.
            _textEvents('Checked ACL boundaries inside bound task workspace.'),
          ],
          onRequest: (req) {
            for (final msg in req.prompt.messages) {
              if (msg.role == ProjectedRole.tool) {
                capturedToolResults.add(msg.content);
              }
            }
          },
        );

        final server = AcpServer(
          peer: serverPeer,
          config: AcpServerConfig(
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              _withMockDriver(cfg, driver),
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

        final newRes = await clientPeer.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
          },
        }) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        // Create a stacked task workspace derived from Bot Home.
        await clientPeer.sendRequest('_fm_agent_os/stack_create', <String, dynamic>{
          'sessionId': sessionId,
          'taskId': 't_acl',
          'title': 'ACL Verification Task',
        });

        // Prompt bound to `t_acl`.
        final promptRes = await clientPeer.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'Check files'},
            ],
            '_meta': <String, dynamic>{
              'fm_agent_os/taskId': 't_acl',
            },
          },
        ) as Map<String, dynamic>;
        expect(promptRes['stopReason'], equals('end_turn'));

        final joined = capturedToolResults.join('\n');
        expect(joined, contains('PROTECTED_PERSONA_PATH'));
        expect(joined, contains('READ_ONLY_SUBPATH'));
        expect(joined, isNot(contains('TOP_SECRET_OTHER_PERSONA_MEMORY')));
      },
    );

    test(
      '[D-817] TA-04 structured stop (needs_input) and cross-server _fm_agent_os/session_resume',
      () async {
        // --- Server Instance 1: triggers sys_request_input and suspends ---
        final pair1 = createStreamPair();
        final serverPeer1 = JsonRpcPeer(
          input: pair1.serverIn,
          output: pair1.serverOut,
        );
        final server1 = AcpServer(
          peer: serverPeer1,
          config: AcpServerConfig(
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              _withMockDriver(
                cfg,
                _ScriptedLlmDriver(<List<LlmStreamEvent>>[
                  <LlmStreamEvent>[
                    LlmToolCallEvent(
                      LlmToolCallSpec(
                        id: 'call_ask',
                        name: 'sys_request_input',
                        arguments: const <String, dynamic>{
                          'question': 'Choose token TTL?',
                          'options': <String>['15m', '60m'],
                          'contextSummary': 'Configuring JWT auth.',
                        },
                      ),
                    ),
                    LlmDoneEvent(
                      LlmChatResponse(
                        content: '',
                        toolCalls: <LlmToolCallSpec>[
                          LlmToolCallSpec(
                            id: 'call_ask',
                            name: 'sys_request_input',
                            arguments: const <String, dynamic>{
                              'question': 'Choose token TTL?',
                              'options': <String>['15m', '60m'],
                              'contextSummary': 'Configuring JWT auth.',
                            },
                          ),
                        ],
                        usage: const LlmUsageTelemetry(
                          promptTokens: 30,
                          completionTokens: 12,
                          durationMs: 5,
                        ),
                      ),
                    ),
                  ],
                ]),
              ),
            ),
          ),
        );
        final clientPeer1 = JsonRpcPeer(
          input: pair1.clientIn,
          output: pair1.clientOut,
        );

        final newRes = await clientPeer1.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          'mcpServers': const <Object>[],
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/contextId': 'card:auth-ttl',
          },
        }) as Map<String, dynamic>;
        final sessionId = newRes['sessionId'] as String;

        final promptRes = await clientPeer1.sendRequest(
          'session/prompt',
          <String, dynamic>{
            'sessionId': sessionId,
            'prompt': <Map<String, dynamic>>[
              <String, dynamic>{'type': 'text', 'text': 'Configure JWT'},
            ],
          },
        ) as Map<String, dynamic>;

        // Root stopReason remains standard ACP v1 "end_turn" (`TA-04`).
        expect(promptRes['stopReason'], equals('end_turn'));
        final summary1 = (promptRes['_meta']
            as Map<String, dynamic>)['fm_agent_os/turnSummary'] as Map<String, dynamic>;
        expect(summary1['stopReasonDetail'], equals('needs_input'));
        expect(summary1['suspended'], isTrue);
        expect(
          (summary1['pendingInput'] as Map)['question'],
          equals('Choose token TTL?'),
        );

        // Dispose Server 1 completely to simulate daemon restart.
        await server1.dispose();
        await pair1.close();

        // --- Server Instance 2 (fresh in-memory state): resumes from disk ---
        final pair2 = createStreamPair();
        final serverPeer2 = JsonRpcPeer(
          input: pair2.serverIn,
          output: pair2.serverOut,
        );
        var sawResumeAnswer = false;
        final server2 = AcpServer(
          peer: serverPeer2,
          config: AcpServerConfig(
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              _withMockDriver(
                cfg,
                _ScriptedLlmDriver(
                  <List<LlmStreamEvent>>[
                    _textEvents('Applied 60m token TTL and completed task.'),
                  ],
                  onRequest: (req) {
                    for (final msg in req.prompt.messages) {
                      if (msg.role == ProjectedRole.user &&
                          msg.content.contains('60m')) {
                        sawResumeAnswer = true;
                      }
                    }
                  },
                ),
              ),
            ),
          ),
        );
        addTearDown(() async {
          await server2.dispose();
          await pair2.close();
        });
        final clientPeer2 = JsonRpcPeer(
          input: pair2.clientIn,
          output: pair2.clientOut,
        );

        final resumeRes = await clientPeer2.sendRequest(
          '_fm_agent_os/session_resume',
          <String, dynamic>{
            'cwd': botHomeDir.path,
            'agentHomeDir': botHomeDir.path,
            'sessionId': sessionId,
            'answerText': 'Use 60m TTL.',
            'selectedOption': '60m',
          },
        ) as Map<String, dynamic>;

        expect(resumeRes['stopReason'], equals('end_turn'));
        expect(resumeRes['sessionId'], equals(sessionId));
        final summary2 = (resumeRes['_meta']
            as Map<String, dynamic>)['fm_agent_os/turnSummary'] as Map<String, dynamic>;
        expect(summary2['stopReasonDetail'], equals('end_turn'));
        expect(summary2['suspended'], isFalse);
        expect(sawResumeAnswer, isTrue);
      },
    );

    test('AcpEventMapper maps new Phase 1-3 syscalls to valid ACP tool kinds', () {
      expect(AcpEventMapper.mapToolKind('sys_skill_noop'), equals('other'));
      expect(AcpEventMapper.mapToolKind('sys_skill_create'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_skill_patch'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_skill_consolidate'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_skill_propose_shared'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_memory_journal_append'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_memory_consolidate'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_persona_bootstrap_commit'), equals('edit'));
      expect(AcpEventMapper.mapToolKind('sys_request_input'), equals('think'));
      expect(AcpEventMapper.mapToolKind('sys_report_blocked'), equals('think'));
    });

    test(
      'restarting AcpServer across --model and --default-model preserves profile.yaml preferredModel priority and does not resurrect stale cliExplicitModel [D-1501]',
      () async {
        Directory(p.join(botHomeDir.path, 'profiles', 'kurumi'))
            .createSync(recursive: true);
        File(p.join(botHomeDir.path, 'profiles', 'kurumi', 'SOUL.md'))
            .writeAsStringSync('# Kurumi');
        File(p.join(botHomeDir.path, 'profiles', 'kurumi', 'profile.yaml'))
            .writeAsStringSync('preferredModel: local-ollama/profile-pref\n');
        Directory(p.join(botHomeDir.path, 'profiles', 'plain'))
            .createSync(recursive: true);
        File(p.join(botHomeDir.path, 'profiles', 'plain', 'SOUL.md'))
            .writeAsStringSync('# Plain');
        expect(
          runJjSync(
            botHomeDir,
            <String>['describe', '-m', 'add kurumi and plain profiles'],
          ).exitCode,
          equals(0),
        );
        expect(
          runJjSync(botHomeDir, <String>['new', '-m', 'wip']).exitCode,
          equals(0),
        );

        // Server 1: launched with explicit --model (startupModel).
        // Under [D-1501]:
        // - kurumi (has preferredModel) -> Layer 3 `local-ollama/profile-pref` beats Layer 5 `--model`.
        // - plain (no preferred/fallback) -> Layer 5 `local-ollama/old-cli`.
        final models1 = <String>[];
        final pair1 = createStreamPair();
        final server1 = AcpServer(
          peer: JsonRpcPeer(input: pair1.serverIn, output: pair1.serverOut),
          config: AcpServerConfig(
            startupModel: 'local-ollama/old-cli',
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              _withMockDriver(
                cfg,
                _ScriptedLlmDriver(
                  <List<LlmStreamEvent>>[
                    _textEvents('reply-1'),
                    _textEvents('reply-1b'),
                  ],
                  onRequest: (req) => models1.add(req.model.canonicalId),
                ),
              ),
            ),
          ),
        );
        final client1 =
            JsonRpcPeer(input: pair1.clientIn, output: pair1.clientOut);
        await client1.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });
        final s1Kurumi =
            await client1.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/personaId': 'kurumi',
            'fm_agent_os/contextId': 'chat:main',
            'fm_agent_os/resume': true,
          },
        }) as Map<String, dynamic>;
        await client1.sendRequest('session/prompt', <String, dynamic>{
          'sessionId': s1Kurumi['sessionId'],
          'prompt': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 1'},
          ],
        });
        final s1Plain =
            await client1.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/personaId': 'plain',
            'fm_agent_os/contextId': 'chat:main',
            'fm_agent_os/resume': true,
          },
        }) as Map<String, dynamic>;
        await client1.sendRequest('session/prompt', <String, dynamic>{
          'sessionId': s1Plain['sessionId'],
          'prompt': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 1 plain'},
          ],
        });
        expect(
          models1,
          equals(<String>[
            'local-ollama/profile-pref',
            'local-ollama/old-cli',
          ]),
        );
        await server1.dispose();
        await pair1.close();

        // Server 2: restarted WITHOUT --model, WITH --default-model (startupFallbackModel).
        // Restored sessions must NOT resurrect stale `local-ollama/old-cli`:
        // - kurumi -> `local-ollama/profile-pref` (Layer 3)
        // - plain -> `local-ollama/default-fallback` (Layer 6)
        final models2 = <String>[];
        final pair2 = createStreamPair();
        final server2 = AcpServer(
          peer: JsonRpcPeer(input: pair2.serverIn, output: pair2.serverOut),
          config: AcpServerConfig(
            startupFallbackModel: 'local-ollama/default-fallback',
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              _withMockDriver(
                cfg,
                _ScriptedLlmDriver(
                  <List<LlmStreamEvent>>[
                    _textEvents('reply-2'),
                    _textEvents('reply-2b'),
                  ],
                  onRequest: (req) => models2.add(req.model.canonicalId),
                ),
              ),
            ),
          ),
        );
        final client2 =
            JsonRpcPeer(input: pair2.clientIn, output: pair2.clientOut);
        await client2.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });
        final s2Kurumi =
            await client2.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/personaId': 'kurumi',
            'fm_agent_os/contextId': 'chat:main',
            'fm_agent_os/resume': true,
          },
        }) as Map<String, dynamic>;
        expect((s2Kurumi['_meta'] as Map)['fm_agent_os/restored'], isTrue);
        await client2.sendRequest('session/prompt', <String, dynamic>{
          'sessionId': s2Kurumi['sessionId'],
          'prompt': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 2'},
          ],
        });
        final s2Plain =
            await client2.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/personaId': 'plain',
            'fm_agent_os/contextId': 'chat:main',
            'fm_agent_os/resume': true,
          },
        }) as Map<String, dynamic>;
        expect((s2Plain['_meta'] as Map)['fm_agent_os/restored'], isTrue);
        await client2.sendRequest('session/prompt', <String, dynamic>{
          'sessionId': s2Plain['sessionId'],
          'prompt': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 2 plain'},
          ],
        });
        expect(
          models2,
          equals(<String>[
            'local-ollama/profile-pref',
            'local-ollama/default-fallback',
          ]),
        );
        await server2.dispose();
        await pair2.close();

        // Server 3: restarted WITH a new --model (startupModel) + --default-model.
        // - kurumi still honors Layer 3 `profile.yaml` (`local-ollama/profile-pref`).
        // - plain (no profile model) switches to new Layer 5 `--model` (`local-ollama/new-cli`).
        final models3 = <String>[];
        final pair3 = createStreamPair();
        final server3 = AcpServer(
          peer: JsonRpcPeer(input: pair3.serverIn, output: pair3.serverOut),
          config: AcpServerConfig(
            startupModel: 'local-ollama/new-cli',
            startupFallbackModel: 'local-ollama/default-fallback',
            bootstrapFactory: (cfg) => KernelBootstrap.create(
              _withMockDriver(
                cfg,
                _ScriptedLlmDriver(
                  <List<LlmStreamEvent>>[
                    _textEvents('reply-3'),
                    _textEvents('reply-3b'),
                  ],
                  onRequest: (req) => models3.add(req.model.canonicalId),
                ),
              ),
            ),
          ),
        );
        addTearDown(() async {
          await server3.dispose();
          await pair3.close();
        });
        final client3 =
            JsonRpcPeer(input: pair3.clientIn, output: pair3.clientOut);
        await client3.sendRequest('initialize', const <String, dynamic>{
          'protocolVersion': 1,
        });
        final s3Kurumi =
            await client3.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/personaId': 'kurumi',
            'fm_agent_os/contextId': 'chat:main',
            'fm_agent_os/resume': true,
          },
        }) as Map<String, dynamic>;
        expect((s3Kurumi['_meta'] as Map)['fm_agent_os/restored'], isTrue);
        await client3.sendRequest('session/prompt', <String, dynamic>{
          'sessionId': s3Kurumi['sessionId'],
          'prompt': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 3'},
          ],
        });
        final s3Plain =
            await client3.sendRequest('session/new', <String, dynamic>{
          'cwd': botHomeDir.path,
          '_meta': <String, dynamic>{
            'fm_agent_os/agentHomeDir': botHomeDir.path,
            'fm_agent_os/personaId': 'plain',
            'fm_agent_os/contextId': 'chat:main',
            'fm_agent_os/resume': true,
          },
        }) as Map<String, dynamic>;
        expect((s3Plain['_meta'] as Map)['fm_agent_os/restored'], isTrue);
        await client3.sendRequest('session/prompt', <String, dynamic>{
          'sessionId': s3Plain['sessionId'],
          'prompt': <Map<String, dynamic>>[
            <String, dynamic>{'type': 'text', 'text': 'turn 3 plain'},
          ],
        });
        expect(
          models3,
          equals(<String>[
            'local-ollama/profile-pref',
            'local-ollama/new-cli',
          ]),
        );
      },
    );
  });
}

KernelBootstrapConfig _withMockDriver(
  KernelBootstrapConfig cfg,
  LlmDriver driver,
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
    systemInstruction: cfg.systemInstruction,
    approvalHandler: cfg.approvalHandler,
    hooks: cfg.hooks,
    llmDrivers: <LlmProviderId, LlmDriver>{
      LlmProviderId.localOllama: driver,
    },
    modelPolicy: cfg.modelPolicy,
    execPolicy: cfg.execPolicy,
    quota: cfg.quota,
    maxStepsPerTurn: cfg.maxStepsPerTurn,
    jjExecutable: cfg.jjExecutable,
    onLlmStreamEvent: cfg.onLlmStreamEvent,
    onPagingReport: cfg.onPagingReport,
    enableStage2Multiprocess: cfg.enableStage2Multiprocess,
    enableStage3Team: cfg.enableStage3Team,
    maxContextTokens: cfg.maxContextTokens,
    mcpServers: cfg.mcpServers,
    skillsDirs: cfg.skillsDirs,
    skillsDirEnv: cfg.skillsDirEnv,
    repoLockRegistry: cfg.repoLockRegistry,
    providerExecutionQueue: cfg.providerExecutionQueue,
    clock: cfg.clock,
    contextReloadIdleThreshold: cfg.contextReloadIdleThreshold,
  );
}

List<LlmStreamEvent> _textEvents(String text) => <LlmStreamEvent>[
      LlmTextDelta(text),
      LlmDoneEvent(
        LlmChatResponse(
          content: text,
          usage: const LlmUsageTelemetry(
            promptTokens: 20,
            completionTokens: 8,
            durationMs: 5,
          ),
        ),
      ),
    ];

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._steps, {this.onRequest});

  final List<List<LlmStreamEvent>> _steps;
  final void Function(LlmChatRequest request)? onRequest;
  int _cursor = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    onRequest?.call(request);
    final idx = _cursor < _steps.length ? _cursor : _steps.length - 1;
    _cursor += 1;
    for (final ev in _steps[idx]) {
      yield ev;
    }
  }
}

class _FakeRetrospectiveExecutor implements RetrospectiveJobExecutor {
  _FakeRetrospectiveExecutor({required this.botHomeDir});

  final String botHomeDir;

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.completed,
      action: 'create',
      mutatedSkills: const <String>['beta-learned'],
      integratedChangeId: 'abcdef123456',
      workspaceCleanedUp: true,
    );
  }
}


