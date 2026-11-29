import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

LlmDoneEvent _done({
  String content = '',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
}) {
  return LlmDoneEvent(
    LlmChatResponse(
      content: content,
      toolCalls: toolCalls,
      usage: const LlmUsageTelemetry(
        promptTokens: 10,
        completionTokens: 5,
        durationMs: 1,
      ),
      finishReason: toolCalls.isEmpty ? 'stop' : 'tool_calls',
    ),
  );
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._handlers);

  final List<List<LlmStreamEvent> Function(LlmChatRequest request)> _handlers;
  final List<LlmChatRequest> recordedRequests = <LlmChatRequest>[];
  int _callIndex = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    recordedRequests.add(request);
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
  group('Persona Bootstrap (Genesis) Phase & TA-07 transition ([D-812], REQ-09)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_bootstrap_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'uninitialized Mode B auto-starts Bootstrap Phase, blocks direct writes, '
      'commits [genesis:default], rejects same-turn 2nd call with EPERM while keeping Segment 0 immutable, '
      'and auto-transitions to Mode B (with readOnlySubpaths) on next turn boundary (TA-07)',
      () async {
        final botHome = p.join(tempRoot.path, 'new_bot_home');
        _initJjRepo(botHome);

        // Turn 1:
        //   Step 1: call sys_persona_bootstrap_commit (succeeds)
        //   Step 2 (same turn!): call sys_persona_bootstrap_commit again (MUST fail EPERM: BOOTSTRAP_ALREADY_COMPLETED)
        //   Step 3: finish Turn 1
        // Turn 2:
        //   Step 1: confirm Mode B context & reply
        final driver = _ScriptedLlmDriver(<List<LlmStreamEvent> Function(LlmChatRequest)>[
          (_) {
            final tc = LlmToolCallSpec(
              id: 'boot_1',
              name: 'sys_persona_bootstrap_commit',
              arguments: const <String, dynamic>{
                'soulMarkdown': '# Partner Soul\nWarm, concise engineering partner.',
                'agentsMarkdown': '# Partner Role\nFollow TDD and safe jj workflows.',
                'memoryMarkdown': '# Initial Memory\nUser prefers Dart 3.14.',
                'workspaceMarkdown': '# Workspace\nShared conventions.',
              },
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(tc),
              _done(toolCalls: <LlmToolCallSpec>[tc]),
            ];
          },
          (_) {
            final tc = LlmToolCallSpec(
              id: 'boot_2_reentry',
              name: 'sys_persona_bootstrap_commit',
              arguments: const <String, dynamic>{
                'soulMarkdown': '# Duplicate Soul',
                'agentsMarkdown': '# Duplicate Role',
                'memoryMarkdown': '# Duplicate Memory',
              },
            );
            return <LlmStreamEvent>[
              LlmToolCallEvent(tc),
              _done(toolCalls: <LlmToolCallSpec>[tc]),
            ];
          },
          (_) => <LlmStreamEvent>[
                const LlmTextDelta('Bootstrap complete!'),
                _done(content: 'Bootstrap complete!'),
              ],
          (_) => <LlmStreamEvent>[
                const LlmTextDelta('Now operating in Mode B.'),
                _done(content: 'Now operating in Mode B.'),
              ],
        ]);

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
          ),
        );
        addTearDown(bootstrap.dispose);

        // 1. Auto-detected Bootstrap Phase
        expect(bootstrap.executionRoots.mode, equals(ExecutionMode.modeB));
        expect(bootstrap.runPhase, equals(SessionRunPhase.bootstrap));
        expect(bootstrap.snapshotGeneration, equals(1));
        expect(
          bootstrap.pcb.memory.systemSegment.pinned.instruction,
          equals(AgentPrompts.bootstrapGenesisInstruction),
        );

        final bootTools = bootstrap.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toSet();
        expect(bootTools, contains('sys_persona_bootstrap_commit'));
        expect(bootTools, contains('sys_request_input'));
        expect(bootTools, isNot(contains('sys_write_file')));
        expect(bootTools, isNot(contains('sys_edit_block')));
        expect(bootTools, isNot(contains('sys_exec')));

        // Direct sys_write_file is blocked by readOnlySubpaths ['/workspace'].
        final directWrite = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_write_file',
            args: const <String, dynamic>{
              'path': '/workspace/SOUL.md',
              'content': 'bypass',
            },
          ),
        );
        expect(directWrite.ok, isFalse);
        expect(directWrite.error!.code, equals(SyscallErrorCode.eacces));
        expect(directWrite.error!.reason, equals('READ_ONLY_SUBPATH'));

        // Invalid content (empty soul) fails EINVAL without creating any files.
        final badCommit = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_persona_bootstrap_commit',
            args: const <String, dynamic>{
              'soulMarkdown': '   ',
              'agentsMarkdown': '# Role',
              'memoryMarkdown': '# Memory',
            },
          ),
        );
        expect(badCommit.ok, isFalse);
        expect(badCommit.error!.code, equals(SyscallErrorCode.einval));
        expect(badCommit.error!.reason, equals('INVALID_BOOTSTRAP_CONTENT'));
        expect(File(p.join(botHome, 'SOUL.md')).existsSync(), isFalse);

        // 2. Run Turn 1: commit + same-turn re-entry attempt
        final t1 = await bootstrap.leadAgent.runTurn(
          userInput: 'Initialize my partner bot.',
        );
        expect(t1.ok, isTrue);
        expect(t1.finalText, equals('Bootstrap complete!'));

        // Segment 0 stayed immutable during Turn 1 (generation == 1, still bootstrap until Turn 2).
        expect(bootstrap.snapshotGeneration, equals(1));
        expect(bootstrap.runPhase, equals(SessionRunPhase.bootstrap));
        expect(bootstrap.hasPendingBootstrapTransition, isTrue);

        // Verify 2nd call in Turn 1 returned EPERM: BOOTSTRAP_ALREADY_COMPLETED.
        final toolResults = bootstrap.pcb.memory.historySegment.turns
            .whereType<CanonicalToolResultTurn>()
            .toList();
        expect(toolResults, hasLength(2));
        expect(toolResults[0].isError, isFalse);
        expect(toolResults[1].isError, isTrue);
        final errJson =
            jsonDecode(toolResults[1].content) as Map<String, dynamic>;
        expect(errJson['code'], equals('EPERM'));
        expect(errJson['reason'], equals('BOOTSTRAP_ALREADY_COMPLETED'));

        // Verify files created and [genesis:default] recorded in jj log (using substring: for jj 0.47.1).
        expect(File(p.join(botHome, 'SOUL.md')).existsSync(), isTrue);
        expect(File(p.join(botHome, 'AGENTS.md')).existsSync(), isTrue);
        expect(File(p.join(botHome, 'MEMORY.md')).existsSync(), isTrue);
        expect(File(p.join(botHome, 'WORKSPACE.md')).existsSync(), isTrue);

        final jjLog = Process.runSync(
          'jj',
          const <String>[
            '--no-pager',
            'log',
            '--no-graph',
            '--ignore-working-copy',
            '-r',
            'description(substring:"[genesis:default]")',
            '-T',
            'description',
          ],
          workingDirectory: botHome,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        expect(jjLog.exitCode, equals(0), reason: '${jjLog.stderr}');
        expect(jjLog.stdout as String, contains('[genesis:default]'));

        // 3. Turn 2 start boundary auto-transitions to Mode B (generation == 2, Task Phase).
        final t2 = await bootstrap.leadAgent.runTurn(
          userInput: 'What is your role now?',
        );
        expect(t2.ok, isTrue);
        expect(bootstrap.runPhase, equals(SessionRunPhase.task));
        expect(bootstrap.snapshotGeneration, equals(2));
        expect(bootstrap.hasPendingBootstrapTransition, isFalse);

        final gen2Instr = bootstrap.pcb.memory.systemSegment.pinned.instruction;
        expect(gen2Instr, contains('<persona_identity>'));
        expect(gen2Instr, contains('Warm, concise engineering partner.'));
        expect(gen2Instr, contains('<role_instructions>'));
        expect(gen2Instr, contains('<episodic_memory authority="reference_only">'));

        final modeBTools = bootstrap.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toSet();
        expect(modeBTools, isNot(contains('sys_persona_bootstrap_commit')));
        expect(modeBTools, contains('sys_skill_read'));
        expect(modeBTools, contains('sys_write_file'));

        // Mode B readOnlySubpaths now protects SOUL.md from direct writes.
        final postTransitionWrite = await bootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: bootstrap.capHandle,
            sessionId: bootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_write_file',
            args: const <String, dynamic>{
              'path': '/workspace/SOUL.md',
              'content': 'overwrite attempt',
            },
          ),
        );
        expect(postTransitionWrite.ok, isFalse);
        expect(postTransitionWrite.error!.code, equals(SyscallErrorCode.eacces));
        expect(postTransitionWrite.error!.reason, equals('READ_ONLY_SUBPATH'));
      },
    );

    test(
      'sub-persona (Mode C) and already-initialized Mode B reject sys_persona_bootstrap_commit with EPERM',
      () async {
        final botHome = p.join(tempRoot.path, 'init_bot');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Already Initialized\n');
        final subDir = Directory(p.join(botHome, 'profiles', 'reviewer'))
          ..createSync(recursive: true);
        File(p.join(subDir.path, 'SOUL.md')).writeAsStringSync('# Reviewer\n');

        final modeBBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
          ),
        );
        addTearDown(modeBBootstrap.dispose);
        expect(modeBBootstrap.runPhase, equals(SessionRunPhase.task));

        final resB = await modeBBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: modeBBootstrap.capHandle,
            sessionId: modeBBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_persona_bootstrap_commit',
            args: const <String, dynamic>{
              'soulMarkdown': '# X',
              'agentsMarkdown': '# Y',
              'memoryMarkdown': '# Z',
            },
          ),
        );
        expect(resB.ok, isFalse);
        expect(resB.error!.code, equals(SyscallErrorCode.eperm));
        expect(resB.error!.reason, equals('BOOTSTRAP_ALREADY_COMPLETED'));

        final modeCBootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            personaId: 'reviewer',
          ),
        );
        addTearDown(modeCBootstrap.dispose);
        final resC = await modeCBootstrap.syscallGate.invoke(
          SyscallContext(
            pid: 1,
            capHandle: modeCBootstrap.capHandle,
            sessionId: modeCBootstrap.sessionId,
          ),
          SyscallRequest(
            name: 'sys_persona_bootstrap_commit',
            args: const <String, dynamic>{
              'soulMarkdown': '# X',
              'agentsMarkdown': '# Y',
              'memoryMarkdown': '# Z',
            },
          ),
        );
        expect(resC.ok, isFalse);
        expect(resC.error!.code, equals(SyscallErrorCode.eperm));
        expect(resC.error!.reason, equals('BOOTSTRAP_ONLY_FOR_DEFAULT_PERSONA'));
      },
    );
  });
}
