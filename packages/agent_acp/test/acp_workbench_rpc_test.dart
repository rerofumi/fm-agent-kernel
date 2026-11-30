import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

const Set<String> _allowedUpdateKeys = <String>{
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

ProcessResult _runJj(String dir, List<String> args) {
  return Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dir,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
}

void _initJjRepo(Directory dir) {
  expect(_runJj(dir.path, const <String>['git', 'init', '--colocate']).exitCode, 0);
  _runJj(dir.path, const <String>['config', 'set', '--repo', 'user.name', 'WP6 Tester']);
  _runJj(dir.path, const <String>['config', 'set', '--repo', 'user.email', 'wp6@example.com']);
  File(p.join(dir.path, 'README.md')).writeAsStringSync('# Repo Seed\n');
  expect(_runJj(dir.path, const <String>['describe', '-m', 'seed']).exitCode, 0);
  expect(_runJj(dir.path, const <String>['new', '-m', 'wip']).exitCode, 0);
}

String _commitFileInJj(
  Directory repo,
  String relPath,
  String content,
  String message,
) {
  final file = File(p.joinAll(<String>[repo.path, ...relPath.split('/')]));
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(content);
  final commitRes = _runJj(repo.path, <String>['commit', '-m', message, relPath]);
  expect(
    commitRes.exitCode,
    0,
    reason: 'jj commit $relPath failed: ${commitRes.stderr}',
  );
  final idRes = _runJj(repo.path, const <String>[
    'log',
    '--no-graph',
    '-r',
    '@-',
    '--ignore-working-copy',
    '-T',
    'change_id.short(12)',
  ]);
  expect(idRes.exitCode, 0);
  return (idRes.stdout as String).trim();
}

void _seedPersonaFiles(
  Directory botHome, {
  String personaId = 'default',
  String? preferredModel,
  String? soulText,
  String? agentsText,
  String? memoryText,
}) {
  final dir = personaId == 'default'
      ? botHome
      : Directory(p.join(botHome.path, 'profiles', personaId));
  dir.createSync(recursive: true);
  if (personaId == 'default') {
    File(p.join(botHome.path, 'WORKSPACE.md'))
        .writeAsStringSync('# Workspace\nShared team workspace rules.\n');
  }
  File(p.join(dir.path, 'SOUL.md')).writeAsStringSync(
    soulText ?? '# SOUL ($personaId)\nCalm, precise specialist persona.\n',
  );
  File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync(
    agentsText ?? '# AGENTS ($personaId)\nDeliver verified changes.\n',
  );
  File(p.join(dir.path, 'MEMORY.md')).writeAsStringSync(
    memoryText ?? '# MEMORY ($personaId)\nInitial episodic memory.\n',
  );
  if (preferredModel != null) {
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "${personaId.toUpperCase()} Specialist"\n'
      'preferred_model: "$preferredModel"\n',
    );
  }
}

void _writeSkillFile(
  Directory skillsRoot,
  String skillName, {
  required String maturity,
  required String description,
  required String body,
  int activatedCount = 3,
  int successCount = 3,
  Map<String, String> resources = const <String, String>{},
}) {
  final skillDir = Directory(p.join(skillsRoot.path, skillName))
    ..createSync(recursive: true);
  File(p.join(skillDir.path, 'SKILL.md')).writeAsStringSync('''---
name: $skillName
description: $description
maturity: $maturity
version: 1
stats:
  activated_count: $activatedCount
  success_count: $successCount
  rework_count: 0
---
$body
''');
  for (final entry in resources.entries) {
    final rf = File(p.joinAll(<String>[skillDir.path, ...entry.key.split('/')]));
    rf.parent.createSync(recursive: true);
    rf.writeAsStringSync(entry.value);
  }
}

class _StreamPair {
  _StreamPair()
      : _c2s = StreamController<List<int>>(),
        _s2c = StreamController<List<int>>();

  final StreamController<List<int>> _c2s;
  final StreamController<List<int>> _s2c;

  Stream<List<int>> get clientIn => _s2c.stream;
  StreamSink<List<int>> get clientOut => _c2s.sink;
  Stream<List<int>> get serverIn => _c2s.stream;
  StreamSink<List<int>> get serverOut => _s2c.sink;

  Future<void> close() async {
    await _c2s.close();
    await _s2c.close();
  }
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver({
    required this.providerId,
    required this.handler,
  });

  @override
  final LlmProviderId providerId;

  final FutureOr<List<LlmStreamEvent>> Function(LlmChatRequest req, int callNum)
      handler;

  int _calls = 0;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final n = ++_calls;
    final events = await handler(request, n);
    for (final ev in events) {
      yield ev;
    }
  }
}

void main() {
  group('WP-6 ACP Workbench RPCs, Cross-Restart Resume, Growth Revert & Stream Purity [REQ-05] ([D-912]..[D-914])',
      () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp6_rpc_');
    });

    tearDown(() async {
      for (var i = 0; i < 8 && tempRoot.existsSync(); i++) {
        try {
          tempRoot.deleteSync(recursive: true);
          break;
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 100));
        }
      }
    });

    test(
        '1. persona_list / persona_inspect (zero HTTP, bootstrap detection, 4 files, skills, proposals, secret redaction, ENOENT)',
        () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_home'))..createSync();
      _initJjRepo(botHome);

      // Register a secret in .agent_os/.env to verify redaction in persona_inspect.
      final envFile = File(p.join(botHome.path, '.agent_os', '.env'));
      envFile.parent.createSync(recursive: true);
      envFile.writeAsStringSync('TEST_SECRET_TOKEN=super-secret-wp6-value\n');

      final pair = _StreamPair();
      final serverPeer = JsonRpcPeer(input: pair.serverIn, output: pair.serverOut);
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final clientPeer = JsonRpcPeer(input: pair.clientIn, output: pair.clientOut);
      await clientPeer.sendRequest('initialize', const <String, dynamic>{
        'protocolVersion': 1,
      });

      // Uninitialized Bot Home -> needsBootstrap == true.
      final uninitList = await clientPeer.sendRequest(
        '_fm_agent_os/persona_list',
        <String, dynamic>{'agentHomeDir': botHome.path},
      ) as Map<String, dynamic>;
      expect(uninitList['botMode'], isTrue);
      expect(uninitList['needsBootstrap'], isTrue);
      expect((uninitList['personas'] as List), hasLength(1));

      // Initialize default + implementer + skills + shared skill + proposal JSON.
      _seedPersonaFiles(
        botHome,
        personaId: 'default',
        soulText: '# Default Soul\nContains secret: super-secret-wp6-value\n',
      );
      _seedPersonaFiles(
        botHome,
        personaId: 'implementer',
        preferredModel: 'local-ollama/qwen3.8:27b',
        agentsText: '# Implementer\nWrites clean Dart implementations.\n',
      );
      _writeSkillFile(
        Directory(p.join(botHome.path, 'profiles', 'implementer', 'skills')),
        'dart-helper',
        maturity: 'verified',
        description: 'Verified Dart helper skill',
        body: 'Always run dart analyze.',
        resources: const <String, String>{
          'references/guide.md': '# Guide\nReference guide.\n',
        },
      );
      _writeSkillFile(
        Directory(p.join(botHome.path, 'profiles', 'implementer', 'skills')),
        'draft-tip',
        maturity: 'tentative',
        description: 'Tentative draft skill',
        body: 'Draft tip.',
        activatedCount: 1,
        successCount: 1,
      );
      _writeSkillFile(
        Directory(p.join(botHome.path, 'shared', 'skills')),
        'team-convention',
        maturity: 'verified',
        description: 'Shared team skill',
        body: 'Shared rules.',
      );
      final proposalFile = File(
        p.join(
          botHome.path,
          'board',
          'proposals',
          'shared_skill_implementer_dart-helper.json',
        ),
      );
      proposalFile.parent.createSync(recursive: true);
      proposalFile.writeAsStringSync(
        jsonEncode(<String, dynamic>{
          'personaId': 'implementer',
          'skillName': 'dart-helper',
          'status': 'proposed',
          'rationale': 'Reusable across personas',
        }),
      );

      final listRes = await clientPeer.sendRequest(
        '_fm_agent_os/persona_list',
        <String, dynamic>{'agentHomeDir': botHome.path},
      ) as Map<String, dynamic>;
      expect(listRes['botMode'], isTrue);
      expect(listRes['needsBootstrap'], isFalse);
      final personas = (listRes['personas'] as List).cast<Map<String, dynamic>>();
      expect(personas.map((e) => e['personaId']), containsAll(<String>['default', 'implementer']));
      final implEntry = personas.firstWhere((e) => e['personaId'] == 'implementer');
      expect(implEntry['personalSkillCount'], equals(2));
      expect(implEntry['verifiedSkillCount'], equals(1));
      expect(implEntry['sharedSkillCount'], equals(1));
      expect(implEntry['pendingProposalCount'], equals(1));

      // persona_inspect for implementer.
      final inspectImpl = await clientPeer.sendRequest(
        '_fm_agent_os/persona_inspect',
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'personaId': 'implementer',
        },
      ) as Map<String, dynamic>;
      expect(inspectImpl['personaId'], equals('implementer'));
      final files = inspectImpl['files'] as Map<String, dynamic>;
      for (final key in const <String>[
        'WORKSPACE.md',
        'SOUL.md',
        'AGENTS.md',
        'MEMORY.md',
      ]) {
        final f = files[key] as Map<String, dynamic>;
        expect(f['exists'], isTrue, reason: 'Expected $key to exist');
        expect((f['charCount'] as int), greaterThan(0));
        expect((f['sha256'] as String), hasLength(64));
      }
      final personalSkills =
          (inspectImpl['personalSkills'] as List).cast<Map<String, dynamic>>();
      expect(personalSkills.map((s) => s['name']), containsAll(<String>['dart-helper', 'draft-tip']));
      final dartHelper =
          personalSkills.firstWhere((s) => s['name'] == 'dart-helper');
      expect(dartHelper['resourceFiles'], contains('references/guide.md'));
      expect((inspectImpl['sharedSkills'] as List), hasLength(1));
      expect((inspectImpl['proposals'] as List), hasLength(1));

      // Secret redaction check on default SOUL.md.
      final inspectDefault = await clientPeer.sendRequest(
        '_fm_agent_os/persona_inspect',
        <String, dynamic>{
          'agentHomeDir': botHome.path,
          'personaId': 'default',
        },
      ) as Map<String, dynamic>;
      final soulContent =
          ((inspectDefault['files'] as Map)['SOUL.md'] as Map)['content'] as String;
      expect(soulContent, isNot(contains('super-secret-wp6-value')));

      // Unknown personaId -> -32602 ENOENT: PERSONA_NOT_FOUND.
      await expectLater(
        clientPeer.sendRequest(
          '_fm_agent_os/persona_inspect',
          <String, dynamic>{
            'agentHomeDir': botHome.path,
            'personaId': 'ghost_persona',
          },
        ),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => e.code, 'code', JsonRpcErrorCodes.invalidParams)
              .having((e) => (e.data as Map)['reason'], 'reason', 'PERSONA_NOT_FOUND'),
        ),
      );
    });

    test(
        '2. board_* & stack_* bidirectional sync + cross-restart board_answer_input Resume (Mode B/C AND Mode A)',
        () async {
      // --- Part A: Mode B/C cross-restart resume + stack_* bidirectional sync ---
      final botHome = Directory(p.join(tempRoot.path, 'bot_resume'))..createSync();
      _initJjRepo(botHome);
      _seedPersonaFiles(botHome, personaId: 'default');
      _seedPersonaFiles(botHome, personaId: 'implementer');

      // Server #1: implementer calls sys_request_input on card_q.
      final driver1 = _ScriptedLlmDriver(
        providerId: LlmProviderId.localOllama,
        handler: (req, n) {
          final userText = req.prompt.messages
              .where((m) => m.role.name == 'user')
              .map((m) => m.content)
              .join('\n');
          if (userText.contains('Ask before editing')) {
            return <LlmStreamEvent>[
              LlmDoneEvent(
                LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_ask_1',
                      name: 'sys_request_input',
                      arguments: const <String, dynamic>{
                        'question': 'Which output filename should I create?',
                        'options': <String>['alpha.txt', 'beta.txt'],
                        'contextSummary': 'Awaiting target filename',
                      },
                    ),
                  ],
                  usage: const LlmUsageTelemetry(
                    promptTokens: 60,
                    completionTokens: 20,
                    durationMs: 20,
                  ),
                ),
              ),
            ];
          }
          return <LlmStreamEvent>[
            const LlmTextDelta('Done.'),
            LlmDoneEvent(
              LlmChatResponse(
                content: 'Done.',
                usage: const LlmUsageTelemetry(
                  promptTokens: 30,
                  completionTokens: 10,
                  durationMs: 10,
                ),
              ),
            ),
          ];
        },
      );

      final pair1 = _StreamPair();
      final server1 = AcpServer(
        peer: JsonRpcPeer(input: pair1.serverIn, output: pair1.serverOut),
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: cfg.workspaceHostRoot,
              agentHomeDir: cfg.agentHomeDir,
              personaId: cfg.personaId,
              executionRoots: cfg.executionRoots,
              sessionId: cfg.sessionId,
              sessionUuid: cfg.sessionUuid,
              startupModel: cfg.startupModel,
              approvalHandler: cfg.approvalHandler,
              hooks: cfg.hooks,
              enableStage2Multiprocess: cfg.enableStage2Multiprocess,
              enableStage3Team: cfg.enableStage3Team,
              stackedTaskManager: cfg.stackedTaskManager,
              boardCoordinator: cfg.boardCoordinator,
              onTeamEvent: cfg.onTeamEvent,
              repoLockRegistry: cfg.repoLockRegistry,
              providerExecutionQueue: cfg.providerExecutionQueue,
              onPagingReport: cfg.onPagingReport,
              onLlmStreamEvent: cfg.onLlmStreamEvent,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver1,
              },
            ),
          ),
        ),
      );
      final client1 = JsonRpcPeer(input: pair1.clientIn, output: pair1.clientOut);
      await client1.sendRequest('initialize', const <String, dynamic>{'protocolVersion': 1});
      final newSess1 = await client1.sendRequest('session/new', <String, dynamic>{
        'cwd': botHome.path,
        '_meta': <String, dynamic>{
          'fm_agent_os/agentHomeDir': botHome.path,
          'fm_agent_os/personaId': 'default',
          'fm_agent_os/contextId': 'chat:main',
        },
      }) as Map<String, dynamic>;
      final sid1 = newSess1['sessionId'] as String;

      // Legacy stack_create should sync bidirectionally into BoardCardStore (`card.md`).
      final legacyCreated = await client1.sendRequest('_fm_agent_os/stack_create', <String, dynamic>{
        'sessionId': sid1,
        'taskId': 'legacy_01',
        'title': 'Legacy Synced Task',
      }) as Map<String, dynamic>;
      expect((legacyCreated['task'] as Map)['taskId'], equals('legacy_01'));
      expect(
        File(p.join(botHome.path, 'board', 'cards', 'legacy_01', 'card.md')).existsSync(),
        isTrue,
      );

      // board_create with autoStart: true -> implementer suspends on sys_request_input.
      final createdQ = await client1.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
        'sessionId': sid1,
        'cardId': 'card_q',
        'title': 'Question Card',
        'description': 'Ask before editing',
        'acceptanceCriteria': 'File created after answer',
        'assigneePersonaId': 'implementer',
        'autoStart': true,
      }) as Map<String, dynamic>;
      expect(createdQ['autoStarted'], isTrue);
      final originalChangeId =
          (createdQ['card'] as Map<String, dynamic>)['workingChangeId'] as String;

      // Deterministically wait for BoardEventBus to reach idle via boardRegistry.
      final coord1 = server1.boardRegistry.getExisting(
        agentHomeDir: botHome.path,
        targetWorkspaceDir: botHome.path,
      )!;
      await coord1.waitForIdle(timeout: const Duration(seconds: 20));

      final listBeforeRestart = await client1.sendRequest('_fm_agent_os/board_list', <String, dynamic>{
        'sessionId': sid1,
      }) as Map<String, dynamic>;
      final cardsBefore =
          (listBeforeRestart['cards'] as List).cast<Map<String, dynamic>>();
      final cardQBefore = cardsBefore.firstWhere((c) => c['cardId'] == 'card_q');
      expect(cardQBefore['state'], equals('needs_input'));
      expect((cardQBefore['pendingInput'] as Map)['question'], contains('Which output filename'));
      expect(cardsBefore.any((c) => c['cardId'] == 'legacy_01'), isTrue);

      // Verify invalid board_answer_input errors before restart.
      await expectLater(
        client1.sendRequest('_fm_agent_os/board_answer_input', <String, dynamic>{
          'sessionId': sid1,
          'cardId': 'card_q',
          'answerText': '   ',
        }),
        throwsA(
          isA<JsonRpcException>()
              .having((e) => (e.data as Map)['reason'], 'reason', 'EMPTY_ANSWER'),
        ),
      );
      await expectLater(
        client1.sendRequest('_fm_agent_os/board_answer_input', <String, dynamic>{
          'sessionId': sid1,
          'cardId': 'legacy_01',
          'answerText': 'Not waiting',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map)['reason'],
            'reason',
            'CARD_NOT_AWAITING_INPUT',
          ),
        ),
      );

      // Dispose Server #1 completely (simulating full daemon shutdown!).
      await server1.dispose();
      await pair1.close();

      // Server #2 (brand-new AcpServer instance on same Bot Home).
      var sawPriorHistoryOnResume = false;
      var resumeStep = 0;
      final driver2 = _ScriptedLlmDriver(
        providerId: LlmProviderId.localOllama,
        handler: (req, n) {
          resumeStep++;
          final joined = req.prompt.messages
              .map((m) => '${m.role.name}:${m.content}')
              .join('\n');
          if (joined.contains('Which output filename') && joined.contains('alpha.txt')) {
            sawPriorHistoryOnResume = true;
          }
          if (resumeStep == 1) {
            return <LlmStreamEvent>[
              LlmDoneEvent(
                LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_write_alpha',
                      name: 'sys_write_file',
                      arguments: const <String, dynamic>{
                        'path': '/workspace/alpha.txt',
                        'content': 'created after restart resume\n',
                        'createOnly': true,
                      },
                    ),
                  ],
                  usage: const LlmUsageTelemetry(
                    promptTokens: 50,
                    completionTokens: 20,
                    durationMs: 20,
                  ),
                ),
              ),
            ];
          }
          return <LlmStreamEvent>[
            const LlmTextDelta('Created alpha.txt after resume.'),
            LlmDoneEvent(
              LlmChatResponse(
                content: 'Created alpha.txt after resume.',
                usage: const LlmUsageTelemetry(
                  promptTokens: 40,
                  completionTokens: 15,
                  durationMs: 15,
                ),
              ),
            ),
          ];
        },
      );

      final pair2 = _StreamPair();
      final server2 = AcpServer(
        peer: JsonRpcPeer(input: pair2.serverIn, output: pair2.serverOut),
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: cfg.workspaceHostRoot,
              agentHomeDir: cfg.agentHomeDir,
              personaId: cfg.personaId,
              executionRoots: cfg.executionRoots,
              sessionId: cfg.sessionId,
              sessionUuid: cfg.sessionUuid,
              startupModel: cfg.startupModel,
              approvalHandler: cfg.approvalHandler,
              hooks: cfg.hooks,
              enableStage2Multiprocess: cfg.enableStage2Multiprocess,
              enableStage3Team: cfg.enableStage3Team,
              stackedTaskManager: cfg.stackedTaskManager,
              boardCoordinator: cfg.boardCoordinator,
              onTeamEvent: cfg.onTeamEvent,
              repoLockRegistry: cfg.repoLockRegistry,
              providerExecutionQueue: cfg.providerExecutionQueue,
              onPagingReport: cfg.onPagingReport,
              onLlmStreamEvent: cfg.onLlmStreamEvent,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver2,
              },
            ),
          ),
        ),
      );
      addTearDown(() async {
        await server2.dispose();
        await pair2.close();
      });

      final client2 = JsonRpcPeer(input: pair2.clientIn, output: pair2.clientOut);
      await client2.sendRequest('initialize', const <String, dynamic>{'protocolVersion': 1});

      final restoredList = await client2.sendRequest('_fm_agent_os/board_list', <String, dynamic>{
        'agentHomeDir': botHome.path,
      }) as Map<String, dynamic>;
      final restoredCards =
          (restoredList['cards'] as List).cast<Map<String, dynamic>>();
      final restoredQ = restoredCards.firstWhere((c) => c['cardId'] == 'card_q');
      expect(restoredQ['state'], equals('needs_input'));
      expect(restoredQ['workingChangeId'], equals(originalChangeId));

      final answerRes = await client2.sendRequest('_fm_agent_os/board_answer_input', <String, dynamic>{
        'agentHomeDir': botHome.path,
        'cardId': 'card_q',
        'answerText': 'Use alpha.txt',
        'selectedOption': 'alpha.txt',
        'wait': true,
      }) as Map<String, dynamic>;
      final resumedCard = answerRes['card'] as Map<String, dynamic>;
      expect(resumedCard['state'], equals('review'));
      expect(resumedCard['workingChangeId'], equals(originalChangeId));
      expect(sawPriorHistoryOnResume, isTrue);
      expect(
        File(p.join(resumedCard['workspaceRoot'] as String, 'alpha.txt')).readAsStringSync(),
        contains('created after restart resume'),
      );

      // Verify SoD violation on bot self-approval, then human approval succeeds.
      expect(
        (resumedCard['implementedByPersonaIds'] as List),
        contains('implementer'),
      );
      await expectLater(
        client2.sendRequest('_fm_agent_os/board_transition', <String, dynamic>{
          'agentHomeDir': botHome.path,
          'cardId': 'card_q',
          'toState': 'done',
          'actorType': 'bot',
          'actorPersonaId': 'implementer',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map)['reason'],
            'reason',
            'SEGREGATION_OF_DUTIES_VIOLATION',
          ),
        ),
      );
      final approved = await client2.sendRequest('_fm_agent_os/board_transition', <String, dynamic>{
        'agentHomeDir': botHome.path,
        'cardId': 'card_q',
        'toState': 'done',
        'actorType': 'human',
      }) as Map<String, dynamic>;
      expect((approved['card'] as Map)['state'], equals('done'));

      // --- Part B: Mode A cross-restart board_answer_input Resume (`personaId: 'mode_a'`, `cwd: card.workspaceRoot`) ---
      final modeARepo = Directory(p.join(tempRoot.path, 'mode_a_resume'))..createSync();
      _initJjRepo(modeARepo);

      final modeADriver1 = _ScriptedLlmDriver(
        providerId: LlmProviderId.localOllama,
        handler: (req, n) => <LlmStreamEvent>[
          const LlmTextDelta('Hit tight budget on step 1.'),
          LlmDoneEvent(
            LlmChatResponse(
              content: 'Hit tight budget on step 1.',
              usage: const LlmUsageTelemetry(
                promptTokens: 100,
                completionTokens: 20,
                durationMs: 20,
              ),
            ),
          ),
        ],
      );
      final mPair1 = _StreamPair();
      final mServer1 = AcpServer(
        peer: JsonRpcPeer(input: mPair1.serverIn, output: mPair1.serverOut),
        config: AcpServerConfig(
          startupModel: 'local-ollama/gemma4:12b',
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: cfg.workspaceHostRoot,
              sessionId: cfg.sessionId,
              sessionUuid: cfg.sessionUuid,
              startupModel: cfg.startupModel,
              approvalHandler: cfg.approvalHandler,
              hooks: cfg.hooks,
              enableStage2Multiprocess: cfg.enableStage2Multiprocess,
              enableStage3Team: cfg.enableStage3Team,
              stackedTaskManager: cfg.stackedTaskManager,
              boardCoordinator: cfg.boardCoordinator,
              repoLockRegistry: cfg.repoLockRegistry,
              providerExecutionQueue: cfg.providerExecutionQueue,
              onPagingReport: cfg.onPagingReport,
              onLlmStreamEvent: cfg.onLlmStreamEvent,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: modeADriver1,
              },
            ),
          ),
        ),
      );
      final mClient1 = JsonRpcPeer(input: mPair1.clientIn, output: mPair1.clientOut);
      await mClient1.sendRequest('initialize', const <String, dynamic>{'protocolVersion': 1});
      final mCreated = await mClient1.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
        'cwd': modeARepo.path,
        'cardId': 'mode_a_card',
        'title': 'Mode A Budget Card',
        'description': 'Exceed tight budget then resume after restart',
        'budget': <String, dynamic>{'maxTotalTokens': 50},
        'autoStart': true,
      }) as Map<String, dynamic>;
      final modeAOrigChangeId =
          (mCreated['card'] as Map<String, dynamic>)['workingChangeId'] as String;
      final mCoord1 = mServer1.boardRegistry.getExisting(
        targetWorkspaceDir: modeARepo.path,
      )!;
      await mCoord1.waitForIdle(timeout: const Duration(seconds: 15));
      expect(mCoord1.getCard('mode_a_card')!.state, equals(BoardCardState.needsInput));
      expect(
        File(p.join(modeARepo.path, '.agent_os', 'kanban', 'cards', 'mode_a_card.json')).existsSync(),
        isTrue,
      );
      // Verify mainline Mode A repo is not polluted with Bot files.
      expect(File(p.join(modeARepo.path, 'SOUL.md')).existsSync(), isFalse);
      expect(Directory(p.join(modeARepo.path, 'board')).existsSync(), isFalse);

      await mServer1.dispose();
      await mPair1.close();

      // Mode A Server #2 (fresh restart)
      final modeADriver2 = _ScriptedLlmDriver(
        providerId: LlmProviderId.localOllama,
        handler: (req, n) => <LlmStreamEvent>[
          const LlmTextDelta('Mode A resumed cleanly after restart.'),
          LlmDoneEvent(
            LlmChatResponse(
              content: 'Mode A resumed cleanly after restart.',
              usage: const LlmUsageTelemetry(
                promptTokens: 40,
                completionTokens: 10,
                durationMs: 15,
              ),
            ),
          ),
        ],
      );
      final mPair2 = _StreamPair();
      final mServer2 = AcpServer(
        peer: JsonRpcPeer(input: mPair2.serverIn, output: mPair2.serverOut),
        config: AcpServerConfig(
          startupModel: 'local-ollama/gemma4:12b',
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: cfg.workspaceHostRoot,
              sessionId: cfg.sessionId,
              sessionUuid: cfg.sessionUuid,
              startupModel: cfg.startupModel,
              approvalHandler: cfg.approvalHandler,
              hooks: cfg.hooks,
              enableStage2Multiprocess: cfg.enableStage2Multiprocess,
              enableStage3Team: cfg.enableStage3Team,
              stackedTaskManager: cfg.stackedTaskManager,
              boardCoordinator: cfg.boardCoordinator,
              repoLockRegistry: cfg.repoLockRegistry,
              providerExecutionQueue: cfg.providerExecutionQueue,
              onPagingReport: cfg.onPagingReport,
              onLlmStreamEvent: cfg.onLlmStreamEvent,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: modeADriver2,
              },
            ),
          ),
        ),
      );
      addTearDown(() async {
        await mServer2.dispose();
        await mPair2.close();
      });

      final mClient2 = JsonRpcPeer(input: mPair2.clientIn, output: mPair2.clientOut);
      await mClient2.sendRequest('initialize', const <String, dynamic>{'protocolVersion': 1});
      final mAnswer = await mClient2.sendRequest('_fm_agent_os/board_answer_input', <String, dynamic>{
        'cwd': modeARepo.path,
        'cardId': 'mode_a_card',
        'answerText': 'Budget raised, finish task',
        'updatedBudget': <String, dynamic>{'maxTotalTokens': 10000},
        'wait': true,
      }) as Map<String, dynamic>;
      final mResumed = mAnswer['card'] as Map<String, dynamic>;
      expect(mResumed['state'], equals('review'));
      expect(mResumed['workingChangeId'], equals(modeAOrigChangeId));
    });

    test(
        '3 & 4. growth_timeline, growth_revert (ws-card-* & uncommitted card.md intact, conflict abandon, non-growth EPERM), and skill_promote_shared',
        () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_growth'))..createSync();
      _initJjRepo(botHome);
      _seedPersonaFiles(botHome, personaId: 'default');
      _seedPersonaFiles(botHome, personaId: 'implementer');
      final genesisId = _commitFileInJj(
        botHome,
        'SOUL.md',
        '# Root Soul\nGenesis committed.\n',
        '[genesis:default] initial persona genesis',
      );

      // Growth G1 (bad habit skill) and unrelated Growth G2 (good skill).
      final g1Id = _commitFileInJj(
        botHome,
        'profiles/implementer/skills/bad-habit/SKILL.md',
        '---\nname: bad-habit\ndescription: Bad habit skill\nmaturity: tentative\nversion: 1\n---\nBad advice.\n',
        '[growth:implementer] create: bad-habit',
      );
      _commitFileInJj(
        botHome,
        'profiles/implementer/skills/good-habit/SKILL.md',
        '---\nname: good-habit\ndescription: Good habit skill\nmaturity: verified\nversion: 1\nstats:\n  activated_count: 4\n  success_count: 4\n  rework_count: 0\n---\nAlways write tests.\n',
        '[growth:implementer] create: good-habit',
      );
      // Add references/guide.md + proposal JSON for good-habit, and a tentative skill.
      final goodRef = File(
        p.join(botHome.path, 'profiles', 'implementer', 'skills', 'good-habit', 'references', 'guide.md'),
      );
      goodRef.parent.createSync(recursive: true);
      goodRef.writeAsStringSync('# Good Guide\nDetails.\n');
      _writeSkillFile(
        Directory(p.join(botHome.path, 'profiles', 'implementer', 'skills')),
        'tentative-only',
        maturity: 'tentative',
        description: 'Not ready for sharing',
        body: 'WIP skill.',
        activatedCount: 1,
        successCount: 1,
      );
      final propPath = p.join(
        botHome.path,
        'board',
        'proposals',
        'shared_skill_implementer_good-habit.json',
      );
      File(propPath)
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(
          jsonEncode(<String, dynamic>{
            'personaId': 'implementer',
            'skillName': 'good-habit',
            'status': 'proposed',
          }),
        );

      // Pair of conflicting growth commits G3 -> G4 on the same file.
      final g3Id = _commitFileInJj(
        botHome,
        'profiles/implementer/skills/conflict-skill/SKILL.md',
        '---\nname: conflict-skill\ndescription: Conflict test\nmaturity: tentative\nversion: 1\n---\nLine A v1\n',
        '[growth:implementer] create: conflict-skill v1',
      );
      _commitFileInJj(
        botHome,
        'profiles/implementer/skills/conflict-skill/SKILL.md',
        '---\nname: conflict-skill\ndescription: Conflict test\nmaturity: tentative\nversion: 1\n---\nLine A v2 overwritten\n',
        '[growth:implementer] patch: conflict-skill v2',
      );

      final growthNotifications = <Map<String, dynamic>>[];
      final pair = _StreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final client = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == '_fm_agent_os/growth_event') {
            growthNotifications.add(Map<String, dynamic>.from(params));
          }
        },
      );
      await client.sendRequest('initialize', const <String, dynamic>{'protocolVersion': 1});

      // Create an active card leaving uncommitted `board/cards/card_active/card.md` on main `@`
      // AND an uncommitted file in isolated `ws-card-card_active`.
      final createdCard = await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
        'agentHomeDir': botHome.path,
        'cardId': 'card_active',
        'title': 'Active Concurrent Card',
        'description': 'Must remain completely untouched during promote & revert',
        'assigneePersonaId': 'implementer',
        'autoStart': false,
      }) as Map<String, dynamic>;
      final activeWsRoot =
          (createdCard['card'] as Map<String, dynamic>)['workspaceRoot'] as String;
      final cardMdFile = File(p.join(botHome.path, 'board', 'cards', 'card_active', 'card.md'));
      expect(cardMdFile.existsSync(), isTrue);
      final originalCardMdBytes = cardMdFile.readAsStringSync();
      final activeWorkFile = File(p.join(activeWsRoot, 'work_in_progress.txt'));
      activeWorkFile.writeAsStringSync('concurrent card edit untouched\n');

      // 4a. skill_promote_shared rejects tentative & missing skills.
      await expectLater(
        client.sendRequest('_fm_agent_os/skill_promote_shared', <String, dynamic>{
          'agentHomeDir': botHome.path,
          'personaId': 'implementer',
          'skillName': 'tentative-only',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map)['reason'],
            'reason',
            'SKILL_NOT_VERIFIED_FOR_SHARED',
          ),
        ),
      );
      await expectLater(
        client.sendRequest('_fm_agent_os/skill_promote_shared', <String, dynamic>{
          'agentHomeDir': botHome.path,
          'personaId': 'implementer',
          'skillName': 'nonexistent-skill',
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map)['reason'],
            'reason',
            'SKILL_NOT_FOUND',
          ),
        ),
      );

      // 4b. skill_promote_shared promotes verified `good-habit` + `references/guide.md`, updates proposal, commits `[growth:shared]`.
      final promoteRes = await client.sendRequest('_fm_agent_os/skill_promote_shared', <String, dynamic>{
        'agentHomeDir': botHome.path,
        'personaId': 'implementer',
        'skillName': 'good-habit',
      }) as Map<String, dynamic>;
      expect(promoteRes['skillName'], equals('good-habit'));
      expect(promoteRes['proposalUpdated'], isTrue);
      expect(promoteRes['copiedResourceFiles'], contains('references/guide.md'));
      expect(
        File(p.join(botHome.path, 'shared', 'skills', 'good-habit', 'SKILL.md')).existsSync(),
        isTrue,
      );
      expect(
        File(p.join(botHome.path, 'shared', 'skills', 'good-habit', 'references', 'guide.md'))
            .existsSync(),
        isTrue,
      );
      final updatedProp =
          jsonDecode(File(propPath).readAsStringSync()) as Map<String, dynamic>;
      expect(updatedProp['status'], equals('promoted'));

      // 3a. growth_timeline returns [growth:*] and [genesis:*] commits (TA-P4-03).
      final timelineRes = await client.sendRequest('_fm_agent_os/growth_timeline', <String, dynamic>{
        'agentHomeDir': botHome.path,
      }) as Map<String, dynamic>;
      final commits = (timelineRes['commits'] as List).cast<Map<String, dynamic>>();
      expect(
        commits.any((c) => (c['description'] as String).contains('[growth:shared] promote_shared: good-habit')),
        isTrue,
      );
      expect(
        commits.any((c) => (c['description'] as String).contains('[genesis:default]')),
        isTrue,
      );

      // 3b. growth_revert rejects non-growth commit ([genesis:*]) with EPERM: NOT_A_GROWTH_COMMIT.
      await expectLater(
        client.sendRequest('_fm_agent_os/growth_revert', <String, dynamic>{
          'agentHomeDir': botHome.path,
          'changeId': genesisId,
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map)['reason'],
            'reason',
            'NOT_A_GROWTH_COMMIT',
          ),
        ),
      );

      // 3c. growth_revert on G1 reverts bad-habit while keeping G2, uncommitted card.md, and ws-card-card_active intact!
      final revertRes = await client.sendRequest('_fm_agent_os/growth_revert', <String, dynamic>{
        'agentHomeDir': botHome.path,
        'changeId': g1Id,
        'reason': 'Remove bad habit',
      }) as Map<String, dynamic>;
      expect(revertRes['kind'], equals('commit_reverted'));
      expect(revertRes['revertedChangeId'], equals(g1Id));
      expect(
        File(p.join(botHome.path, 'profiles', 'implementer', 'skills', 'bad-habit', 'SKILL.md'))
            .existsSync(),
        isFalse,
      );
      expect(
        File(p.join(botHome.path, 'profiles', 'implementer', 'skills', 'good-habit', 'SKILL.md'))
            .existsSync(),
        isTrue,
      );
      expect(cardMdFile.readAsStringSync(), equals(originalCardMdBytes));
      expect(activeWorkFile.readAsStringSync(), equals('concurrent card edit untouched\n'));
      final wsListOut = _runJj(botHome.path, const <String>['workspace', 'list']).stdout as String;
      expect(wsListOut, contains('ws-card-card_active'));

      // 3d. growth_revert on conflicting G3 abandons staging and keeps main @ & card intact.
      await expectLater(
        client.sendRequest('_fm_agent_os/growth_revert', <String, dynamic>{
          'agentHomeDir': botHome.path,
          'changeId': g3Id,
        }),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map)['reason'],
            'reason',
            'GROWTH_REVERT_CONFLICT',
          ),
        ),
      );
      expect(cardMdFile.readAsStringSync(), equals(originalCardMdBytes));
      expect(activeWorkFile.readAsStringSync(), equals('concurrent card edit untouched\n'));

      // Verify growth_event notifications carry unified {personaId, contextId, runPhase}.
      expect(growthNotifications.length, greaterThanOrEqualTo(2));
      for (final ev in growthNotifications) {
        expect(ev['personaId'], isA<String>());
        expect(ev['contextId'], equals('growth:governance'));
        expect(ev['runPhase'], equals('retrospective'));
      }
    });

    test(
        '5. stream notification actor metadata (_meta["fm_agent_os/actor"]), ACP v1 root purity, @mention routing, and status board anchor',
        () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_stream'))..createSync();
      _initJjRepo(botHome);
      _seedPersonaFiles(botHome, personaId: 'default');
      _seedPersonaFiles(botHome, personaId: 'architect');
      _seedPersonaFiles(botHome, personaId: 'implementer');

      final driver = _ScriptedLlmDriver(
        providerId: LlmProviderId.localOllama,
        handler: (req, n) {
          final sys = req.prompt.messages.first.content;
          if (sys.contains('SOUL (architect)')) {
            return <LlmStreamEvent>[
              const LlmTextDelta('Architect design advice.'),
              LlmDoneEvent(
                LlmChatResponse(
                  content: 'Architect design advice.',
                  usage: const LlmUsageTelemetry(
                    promptTokens: 35,
                    completionTokens: 10,
                    durationMs: 15,
                  ),
                ),
              ),
            ];
          }
          return <LlmStreamEvent>[
            const LlmTextDelta('Implementer card execution complete.'),
            LlmDoneEvent(
              LlmChatResponse(
                content: 'Implementer card execution complete.',
                usage: const LlmUsageTelemetry(
                  promptTokens: 45,
                  completionTokens: 12,
                  durationMs: 15,
                ),
              ),
            ),
          ];
        },
      );

      final sessionUpdates = <Map<String, dynamic>>[];
      final boardEvents = <Map<String, dynamic>>[];
      final teamEvents = <Map<String, dynamic>>[];

      final pair = _StreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(
          defaultAgentHomeDir: botHome.path,
          startupModel: 'local-ollama/gemma4:12b',
          bootstrapFactory: (cfg) => KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: cfg.workspaceHostRoot,
              agentHomeDir: cfg.agentHomeDir,
              personaId: cfg.personaId,
              executionRoots: cfg.executionRoots,
              sessionId: cfg.sessionId,
              sessionUuid: cfg.sessionUuid,
              startupModel: cfg.startupModel,
              approvalHandler: cfg.approvalHandler,
              hooks: cfg.hooks,
              enableStage2Multiprocess: cfg.enableStage2Multiprocess,
              enableStage3Team: cfg.enableStage3Team,
              stackedTaskManager: cfg.stackedTaskManager,
              boardCoordinator: cfg.boardCoordinator,
              onTeamEvent: cfg.onTeamEvent,
              repoLockRegistry: cfg.repoLockRegistry,
              providerExecutionQueue: cfg.providerExecutionQueue,
              onPagingReport: cfg.onPagingReport,
              onLlmStreamEvent: cfg.onLlmStreamEvent,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: driver,
              },
            ),
          ),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final client = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
        onNotification: (method, params) {
          if (method == 'session/update') {
            sessionUpdates.add(Map<String, dynamic>.from(params));
          } else if (method == '_fm_agent_os/board_event') {
            boardEvents.add(Map<String, dynamic>.from(params));
          } else if (method == '_fm_agent_os/team_event') {
            teamEvents.add(Map<String, dynamic>.from(params));
          }
        },
      );

      await client.sendRequest('initialize', const <String, dynamic>{'protocolVersion': 1});
      final newRes = await client.sendRequest('session/new', <String, dynamic>{
        'cwd': botHome.path,
        '_meta': <String, dynamic>{
          'fm_agent_os/agentHomeDir': botHome.path,
          'fm_agent_os/personaId': 'default',
          'fm_agent_os/contextId': 'chat:main',
        },
      }) as Map<String, dynamic>;
      final defaultSid = newRes['sessionId'] as String;

      // Trigger auto-dispatched card session AND @architect routed chat concurrently.
      await client.sendRequest('_fm_agent_os/board_create', <String, dynamic>{
        'sessionId': defaultSid,
        'cardId': 'card_stream',
        'title': 'Stream Test Card',
        'description': 'Verify auto-wired ACP updates',
        'acceptanceCriteria': 'Updates carry actor metadata',
        'assigneePersonaId': 'implementer',
        'autoStart': true,
      });

      final mentionRes = await client.sendRequest('session/prompt', <String, dynamic>{
        'sessionId': defaultSid,
        'prompt': const <Map<String, dynamic>>[
          <String, dynamic>{'type': 'text', 'text': '@architect Review architecture'},
        ],
      }) as Map<String, dynamic>;
      expect(mentionRes['stopReason'], equals('end_turn'));

      final coord = server.boardRegistry.getExisting(
        agentHomeDir: botHome.path,
        targetWorkspaceDir: botHome.path,
      )!;
      await coord.waitForIdle(timeout: const Duration(seconds: 20));

      // Verify _fm_agent_os/status exposes daemonPid and board idle anchor.
      final statusDaemon =
          await client.sendRequest('_fm_agent_os/status', const <String, dynamic>{})
              as Map<String, dynamic>;
      expect(statusDaemon['daemonPid'], isA<int>());
      expect((statusDaemon['board'] as Map)['isIdle'], isTrue);

      final statusSess = await client.sendRequest('_fm_agent_os/status', <String, dynamic>{
        'sessionId': defaultSid,
      }) as Map<String, dynamic>;
      expect(statusSess['daemonPid'], isA<int>());
      expect((statusSess['board'] as Map)['isIdle'], isTrue);

      // Verify EVERY session/update notification obeys ACP v1 root purity AND carries _meta['fm_agent_os/actor'].
      expect(sessionUpdates, isNotEmpty);
      final seenPersonas = <String>{};
      final seenContexts = <String>{};
      for (final frame in sessionUpdates) {
        final update = Map<String, dynamic>.from(frame['update'] as Map);
        for (final key in update.keys) {
          expect(
            _allowedUpdateKeys.contains(key),
            isTrue,
            reason: 'Non-standard root key "$key" in session/update: $update',
          );
        }
        final meta = update['_meta'] as Map<String, dynamic>;
        final actor = meta['fm_agent_os/actor'] as Map<String, dynamic>;
        expect(actor['personaId'], isA<String>());
        expect(actor['contextId'], isA<String>());
        expect(actor['runPhase'], isA<String>());
        seenPersonas.add(actor['personaId'] as String);
        seenContexts.add(actor['contextId'] as String);
      }
      expect(seenPersonas, containsAll(<String>['architect', 'implementer']));
      expect(seenContexts, containsAll(<String>['chat:main', 'card:card_stream']));

      // Verify board_event and team_event notifications carry {personaId, contextId, runPhase}.
      expect(boardEvents, isNotEmpty);
      for (final ev in boardEvents) {
        expect(ev['personaId'], isA<String>());
        expect(ev['contextId'], isA<String>());
        expect(ev['runPhase'], isA<String>());
      }
      expect(teamEvents, isNotEmpty);
      expect(teamEvents.any((e) => e['eventKind'] == 'mention_routed'), isTrue);
      for (final ev in teamEvents) {
        expect(ev['personaId'], isA<String>());
        expect(ev['contextId'], isA<String>());
        expect(ev['runPhase'], isA<String>());
      }
    });
  });
}
