import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

LlmDoneEvent _done({
  String content = '',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
}) =>
    makeLlmDoneEvent(content: content, toolCalls: toolCalls);

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._handlers);

  final List<List<LlmStreamEvent> Function(LlmChatRequest request)> _handlers;
  int _callIndex = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final idx = _callIndex < _handlers.length ? _callIndex : _handlers.length - 1;
    _callIndex += 1;
    for (final event in _handlers[idx](request)) {
      yield event;
    }
  }
}

void _initJjRepo(String dirPath) {
  Directory(dirPath).createSync(recursive: true);
  final res = Process.runSync(
    'jj',
    const <String>['git', 'init', '--colocate'],
    workingDirectory: dirPath,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError('jj git init failed in $dirPath: ${res.stderr}');
  }
}

void main() {
  group('Structured Stop & Orphan tool_call_id Closure ([D-817], REQ-12)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_stop_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
      'sys_request_input closes all trailing unexecuted toolCalls with SKIPPED_DUE_TO_TURN_SUSPEND (0 orphan tool_call_ids)',
      () async {
        final botHome = p.join(tempRoot.path, 'stop_bot');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul\n');
        File(p.join(botHome, 'sample.txt')).writeAsStringSync('line 1\nline 2\n');

        // Single assistant step emits 3 tool calls:
        // 1. sys_read_lines (executes)
        // 2. sys_request_input (succeeds -> suspends turn!)
        // 3. sys_write_file (MUST NOT execute, MUST get synthetic SKIPPED_DUE_TO_TURN_SUSPEND result)
        final driver = _ScriptedLlmDriver(<List<LlmStreamEvent> Function(LlmChatRequest)>[
          (_) {
            final calls = <LlmToolCallSpec>[
              LlmToolCallSpec(
                id: 'c1',
                name: 'sys_read_lines',
                arguments: const <String, dynamic>{'path': '/workspace/sample.txt'},
              ),
              LlmToolCallSpec(
                id: 'c2',
                name: 'sys_request_input',
                arguments: const <String, dynamic>{
                  'question': 'Choose token TTL?',
                  'options': <String>['15m', '60m'],
                  'contextSummary': 'Implementing JWT middleware.',
                },
              ),
              LlmToolCallSpec(
                id: 'c3',
                name: 'sys_write_file',
                arguments: const <String, dynamic>{
                  'path': '/workspace/should_not_exist.txt',
                  'content': 'should never be written',
                },
              ),
            ];
            return <LlmStreamEvent>[
              for (final tc in calls) LlmToolCallEvent(tc),
              _done(toolCalls: calls),
            ];
          },
        ]);

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          ),
        );
        addTearDown(bootstrap.dispose);

        final result = await bootstrap.leadAgent.runTurn(
          userInput: 'Implement JWT auth.',
        );

        expect(result.ok, isTrue);
        expect(result.stopReason, equals(StopReason.needsInput));
        expect(result.isSuspended, isTrue);
        expect(result.pendingInput, isNotNull);
        expect(result.pendingInput!.question, equals('Choose token TTL?'));
        expect(result.pendingInput!.options, equals(<String>['15m', '60m']));
        expect(result.blockReport, isNull);

        // Trailing sys_write_file MUST NOT have executed.
        expect(File(p.join(botHome, 'should_not_exist.txt')).existsSync(), isFalse);

        // Verify 1:1 pairing between assistant toolCalls and CanonicalToolResultTurn (0 orphans).
        final turns = bootstrap.pcb.memory.historySegment.turns;
        final assistantTurn = turns.whereType<CanonicalAssistantTurn>().single;
        final resultTurns = turns.whereType<CanonicalToolResultTurn>().toList();
        expect(assistantTurn.toolCalls, hasLength(3));
        expect(resultTurns, hasLength(3));

        for (var i = 0; i < 3; i++) {
          expect(
            resultTurns[i].canonicalCallId,
            equals(assistantTurn.toolCalls[i].canonicalCallId),
          );
        }
        expect(resultTurns[0].isError, isFalse);
        expect(resultTurns[1].isError, isFalse);
        expect(resultTurns[2].isError, isTrue);
        final skippedPayload =
            jsonDecode(resultTurns[2].content) as Map<String, dynamic>;
        final skippedErr = skippedPayload['error'] as Map<String, dynamic>;
        expect(skippedErr['code'], equals('ECANCELLED'));
        expect(skippedErr['reason'], equals('SKIPPED_DUE_TO_TURN_SUSPEND'));
      },
    );

    test(
      'sys_report_blocked maps blockerType to StopReason.blocked / replanRequired and validates invalid args without suspending',
      () async {
        final botHome = p.join(tempRoot.path, 'block_bot');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul\n');

        // Step 1: invalid blockerType -> EINVAL recoverable, loop continues!
        // Step 2: valid replan_required -> StopReason.replanRequired
        final driver = _ScriptedLlmDriver(<List<LlmStreamEvent> Function(LlmChatRequest)>[
          (_) {
            final tc = LlmToolCallSpec(
              id: 'b1',
              name: 'sys_report_blocked',
              arguments: const <String, dynamic>{
                'reason': 'API mismatch',
                'blockerType': 'unknown_type',
              },
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(tc),
              _done(toolCalls: <LlmToolCallSpec>[tc]),
            ];
          },
          (_) {
            final tc = LlmToolCallSpec(
              id: 'b2',
              name: 'sys_report_blocked',
              arguments: const <String, dynamic>{
                'reason': 'Spec requires async callback',
                'blockerType': 'replan_required',
                'details': 'Upstream API is async-only.',
              },
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(tc),
              _done(toolCalls: <LlmToolCallSpec>[tc]),
            ];
          },
        ]);

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          ),
        );
        addTearDown(bootstrap.dispose);

        final res = await bootstrap.leadAgent.runTurn(userInput: 'Build sync adapter');
        expect(res.ok, isTrue);
        expect(res.steps, equals(2));
        expect(res.stopReason, equals(StopReason.replanRequired));
        expect(res.isSuspended, isTrue);
        expect(res.blockReport, isNotNull);
        expect(res.blockReport!.blockerType, equals('replan_required'));

        // Verify counter restore API preserves monotonic IDs
        bootstrap.leadAgent.restoreCounters(turnCounter: 10, canonicalCallSeq: 42);
        expect(bootstrap.leadAgent.turnCounter, equals(10));
        expect(bootstrap.leadAgent.canonicalCallSeq, equals(42));
      },
    );
  });

  group('Multi-session WorkspaceWorker isolation, ACL inheritance & priority ([D-804], [D-813], [D-816])', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_worker_iso_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
      'two concurrent sessions sharing JjRepositoryLockRegistry spawn pid==2 WorkspaceWorkers '
      'with distinct ws-<sessionShort>-p2 names, linear jj op log, inherited multi-layer ACLs, and normal child priority',
      () async {
        final botHome = p.join(tempRoot.path, 'shared_bot_home');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Default Soul\n');
        final revDir = Directory(p.join(botHome, 'profiles', 'reviewer'))
          ..createSync(recursive: true);
        File(p.join(revDir.path, 'MEMORY.md')).writeAsStringSync('Reviewer secret\n');
        final archDir = Directory(p.join(botHome, 'profiles', 'architect'))
          ..createSync(recursive: true);
        File(p.join(archDir.path, 'SOUL.md')).writeAsStringSync('# Architect Soul\n');
        File(p.join(botHome, 'README.md')).writeAsStringSync('# Base\n');

        // Commit base files
        final desc = Process.runSync(
          'jj',
          const <String>['describe', '-m', 'base commit'],
          workingDirectory: botHome,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        expect(desc.exitCode, equals(0));
        final newC = Process.runSync(
          'jj',
          const <String>['new'],
          workingDirectory: botHome,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        expect(newC.exitCode, equals(0));

        final sharedLockRegistry = JjRepositoryLockRegistry();
        final sharedQueue = ProviderExecutionQueue(
          configuredMaxConcurrency: const <String, int>{'local-ollama': 2},
        );

        // Build two concurrent sessions on the SAME repository.
        KernelBootstrap makeSession(String sessionId, String outFile) {
          final childDriver = _ScriptedLlmDriver(<List<LlmStreamEvent> Function(LlmChatRequest)>[
            (_) {
              final calls = <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'w1',
                  name: 'sys_read_lines',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/profiles/reviewer/MEMORY.md',
                  },
                ),
                LlmToolCallSpec(
                  id: 'w2',
                  name: 'sys_write_file',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/SOUL.md',
                    'content': 'child tamper',
                  },
                ),
                LlmToolCallSpec(
                  id: 'w3',
                  name: 'sys_write_file',
                  arguments: <String, dynamic>{
                    'path': '/workspace/$outFile',
                    'content': 'written by $sessionId\n',
                  },
                ),
              ];
              return <LlmStreamEvent>[
                for (final tc in calls) LlmToolCallEvent(tc),
                _done(toolCalls: calls),
              ];
            },
            (_) {
              final tc = LlmToolCallSpec(
                id: 'w4',
                name: 'sys_exit',
                arguments: <String, dynamic>{
                  'exitCode': 0,
                  'summary': 'done $sessionId',
                },
              );
              return <LlmStreamEvent>[
                LlmToolCallEvent(tc),
                _done(toolCalls: <LlmToolCallSpec>[tc]),
              ];
            },
          ]);

          return KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              personaId: 'architect',
              sessionId: sessionId,
              enableStage2Multiprocess: true,
              enableStage3Team: true,
              repoLockRegistry: sharedLockRegistry,
              providerExecutionQueue: sharedQueue,
              executionPriority: ExecutionPriority.high,
              childWorkerBackend: const GreenTaskChildWorkerBackend(),
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: childDriver,
              },
            ),
          );
        }

        final sessionA = makeSession('sess_alpha', 'out_a.txt');
        final sessionB = makeSession('sess_beta', 'out_b.txt');
        addTearDown(sessionA.dispose);
        addTearDown(sessionB.dispose);

        final ctxA = SyscallContext(
          pid: 1,
          capHandle: sessionA.capHandle,
          sessionId: sessionA.sessionId,
        );
        final ctxB = SyscallContext(
          pid: 1,
          capHandle: sessionB.capHandle,
          sessionId: sessionB.sessionId,
        );

        // Concurrently spawn pid==2 WorkspaceWorker in BOTH sessions!
        final spawnResults = await Future.wait(<Future<SyscallResult<Map<String, dynamic>>>>[
          sessionA.syscallGate.invoke(
            ctxA,
            SyscallRequest(
              name: 'sys_spawn',
              args: const <String, dynamic>{
                'profile': 'workspace_worker',
                'taskPrompt': 'Edit out_a.txt',
              },
            ),
          ),
          sessionB.syscallGate.invoke(
            ctxB,
            SyscallRequest(
              name: 'sys_spawn',
              args: const <String, dynamic>{
                'profile': 'workspace_worker',
                'taskPrompt': 'Edit out_b.txt',
              },
            ),
          ),
        ]);

        expect(spawnResults[0].ok, isTrue, reason: '${spawnResults[0].error}');
        expect(spawnResults[1].ok, isTrue, reason: '${spawnResults[1].error}');

        final wsA = spawnResults[0].value!['workspaceName'] as String;
        final wsB = spawnResults[1].value!['workspaceName'] as String;
        expect(spawnResults[0].value!['childPid'], equals(2));
        expect(spawnResults[1].value!['childPid'], equals(2));
        expect(
          wsA,
          equals('ws-${JjWorkspaceOps.sessionShortId('sess_alpha')}-p2'),
        );
        expect(
          wsB,
          equals('ws-${JjWorkspaceOps.sessionShortId('sess_beta')}-p2'),
        );
        expect(wsA, isNot(equals(wsB)));

        // Verify child PCB inherited ExecutionPriority.normal (from high parent) and multi-layer ACLs.
        final childPcbA = sessionA.processTable.getProcess(2)!;
        expect(childPcbA.executionPriority, equals(ExecutionPriority.normal));
        expect(
          childPcbA.namespace.deniedSubpaths,
          contains('/workspace/profiles/reviewer/MEMORY.md'),
        );
        expect(
          childPcbA.namespace.readOnlySubpaths,
          contains('/workspace/SOUL.md'),
        );

        // Wait for both children to complete.
        final waitResults = await Future.wait(<Future<SyscallResult<Map<String, dynamic>>>>[
          sessionA.syscallGate.invoke(
            ctxA,
            SyscallRequest(name: 'sys_wait', args: const <String, dynamic>{}),
          ),
          sessionB.syscallGate.invoke(
            ctxB,
            SyscallRequest(name: 'sys_wait', args: const <String, dynamic>{}),
          ),
        ]);
        expect(waitResults[0].ok, isTrue);
        expect(waitResults[1].ok, isTrue);

        // Verify both children got EACCES for reviewer MEMORY.md & SOUL.md, and succeeded on out_*.txt.
        final childTurnsA = childPcbA.memory.historySegment.turns
            .whereType<CanonicalToolResultTurn>()
            .toList();
        expect(childTurnsA[0].isError, isTrue);
        expect(childTurnsA[0].content, contains('PROTECTED_PERSONA_PATH'));
        expect(childTurnsA[1].isError, isTrue);
        expect(childTurnsA[1].content, contains('READ_ONLY_SUBPATH'));
        expect(childTurnsA[2].isError, isFalse);

        // Verify jj op log has strictly linear history (no divergent op parents > 1).
        final opLog = Process.runSync(
          'jj',
          const <String>[
            '--no-pager',
            'op',
            'log',
            '--no-graph',
            '-n',
            '20',
            '-T',
            'parents.len() ++ "\\n"',
          ],
          workingDirectory: botHome,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        expect(opLog.exitCode, equals(0), reason: '${opLog.stderr}');
        final parentCounts = const LineSplitter()
            .convert(opLog.stdout as String)
            .map((l) => l.trim())
            .where((l) => l.isNotEmpty)
            .map(int.parse)
            .toList();
        expect(
          parentCounts.every((c) => c <= 1),
          isTrue,
          reason: 'Expected strictly linear jj op log (<= 1 parent), got $parentCounts',
        );
      },
    );
  });
  group('IsolateWorkerHost [D-907] post-usage quota', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_d907_quota_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
      'IsolateWorkerHost [D-907] enforces maxUncachedPromptTokens in _checkPostUsageQuota and suppresses Supervisor retry on UNCACHED_TOKEN_QUOTA_EXCEEDED',
      () async {
        final targetRepo = p.join(tempRoot.path, 'target_repo');
        _initJjRepo(targetRepo);
        var toolCallExecuted = false;
        final llm = ScriptedFakeLlmDriver(
          responses: <LlmChatResponse>[
            LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'tc_child_1',
                  name: 'sys_read_lines',
                  arguments: <String, dynamic>{
                    'path': '/workspace/main.txt',
                    'startLine': 1,
                    'endLine': 2,
                  },
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 1000,
                completionTokens: 50,
                cachedTokens: 100,
                durationMs: 1,
              ),
              finishReason: 'tool_calls',
            ),
          ],
        );

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: targetRepo,
            enableStage2Multiprocess: true,
            quota: const ResourceQuota(
              maxChildProcesses: 4,
              maxSyscallCountPerTurn: 64,
              maxTotalTokens: 10000,
              maxUncachedPromptTokens: 600,
            ),
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: llm,
            },
            childWorkerBackend: const GreenTaskChildWorkerBackend(),
            hooks: <SyscallHook>[
              _ReadLinesSpyHook(() => toolCallExecuted = true),
            ],
          ),
        );
        addTearDown(bootstrap.dispose);

        final ctx = SyscallContext(
          pid: 1,
          capHandle: bootstrap.capHandle,
          sessionId: bootstrap.sessionId,
        );

        final spawnRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_spawn',
            args: const <String, dynamic>{
              'profile': 'explorer',
              'taskPrompt': 'Read main.txt',
              'maxTotalTokens': 5000,
              'supervision': <String, dynamic>{
                'restart': 'on_failure',
                'maxRetries': 2,
              },
            },
          ),
        );
        expect(spawnRes.ok, isTrue, reason: '${spawnRes.error}');
        final childPid = spawnRes.value!['childPid'] as int;

        final waitRes = await bootstrap.syscallGate.invoke(
          ctx,
          SyscallRequest(
            name: 'sys_wait',
            args: <String, dynamic>{
              'pids': <int>[childPid],
              'timeoutMs': 15000,
            },
          ),
        );
        expect(waitRes.ok, isTrue, reason: '${waitRes.error}');
        final children = (waitRes.value!['children'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(children, hasLength(1));
        final childExit = children.first;
        expect(childExit['ok'], isFalse);
        expect(childExit['reason'], 'UNCACHED_TOKEN_QUOTA_EXCEEDED');
        expect(childExit['errorCode'], 'EDQUOT');
        expect(toolCallExecuted, isFalse);
        final attempts = childExit['attempts'] as List<dynamic>;
        expect(attempts, hasLength(1));
        expect(bootstrap.pcb.quotaUsage.uncachedPromptTokensUsed, equals(900));
        expect(bootstrap.pcb.quotaUsage.donatedUncachedPromptTokensOut, 0);
      },
    );
  });

}

class _ReadLinesSpyHook extends BaseSyscallHook {
  _ReadLinesSpyHook(this._onRead);

  final void Function() _onRead;

  @override
  String get name => 'read_lines_spy';

  @override
  Future<void> afterSyscall(
    SyscallHookContext context,
    SyscallResult<Map<String, dynamic>> result,
  ) async {
    if (context.syscallName == 'sys_read_lines') {
      _onRead();
    }
  }
}
