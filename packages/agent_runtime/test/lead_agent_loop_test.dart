import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/src/process_runner.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('ModelResolver priority 1..4 [D-002] §2.1(2)', () {
    test('resolves turnOverride > sessionSelected > startupModel > default', () {
      final resolver = ModelResolver();

      // Priority 4: default
      expect(
        resolver.resolveForTurn().value!.canonicalId,
        equals('local-ollama/gemma4:12b'),
      );

      // Priority 3: startupModel
      expect(resolver.setStartupModel('ollama-cloud/gpt-oss:120b').ok, isTrue);
      expect(
        resolver.resolveForTurn().value!.canonicalId,
        equals('ollama-cloud/gpt-oss:120b'),
      );

      // Priority 2: sessionSelected (/model)
      expect(
        resolver.setSessionModel('openrouter/anthropic/claude-sonnet-4').ok,
        isTrue,
      );
      expect(
        resolver.resolveForTurn().value!.canonicalId,
        equals('openrouter/anthropic/claude-sonnet-4'),
      );

      // Priority 1: turnOverride applies ONLY to that turn and does not mutate sessionSelected.
      expect(
        resolver
            .resolveForTurn(turnOverride: 'local-ollama/ministral-3:14b')
            .value!
            .canonicalId,
        equals('local-ollama/ministral-3:14b'),
      );
      expect(
        resolver.resolveForTurn().value!.canonicalId,
        equals('openrouter/anthropic/claude-sonnet-4'),
      );
    });

    test('rejects invalid model identifiers with EINVAL without overwriting valid state', () {
      final resolver = ModelResolver(startupModel: 'local-ollama/gemma4:12b');
      final badSet = resolver.setSessionModel('INVALID_PROVIDER/gpt-4o');
      expect(badSet.ok, isFalse);
      expect(badSet.error!.code, equals(SyscallErrorCode.einval));
      expect(
        resolver.resolveForTurn().value!.canonicalId,
        equals('local-ollama/gemma4:12b'),
      );

      final badTurn = resolver.resolveForTurn(turnOverride: 'invalid_no_slash');
      expect(badTurn.ok, isFalse);
      expect(badTurn.error!.code, equals(SyscallErrorCode.einval));

      // Plan A ([D-3201]): syntactically valid undeclared dynamic provider is rejected
      // downstream when modelValidator is attached.
      final policy = ModelPolicy(
        config: ModelsConfig.defaults(),
        envLoader: LlmEnvLoader(processEnvironment: const <String, String>{}),
      );
      final validatedResolver = ModelResolver(
        startupModel: 'local-ollama/gemma4:12b',
        modelValidator: policy.validateModel,
      );
      final undeclaredSet =
          validatedResolver.setSessionModel('unknown-provider/gpt-4o');
      expect(undeclaredSet.ok, isFalse);
      expect(undeclaredSet.error!.code, equals(SyscallErrorCode.einval));
      expect(undeclaredSet.error!.reason, equals('UNKNOWN_PROVIDER'));
      expect(
        validatedResolver.resolveForTurn().value!.canonicalId,
        equals('local-ollama/gemma4:12b'),
      );
    });
  });

  group('LeadAgent ReAct loop & GreenTaskProcessRunner [D-005]', () {
    late Directory tempRoot;
    late ProcessControlBlock pcb;
    late AuditLogger auditLogger;
    late SyscallGate gate;
    late ModelResolver modelResolver;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_loop_test_');
      auditLogger = AuditLogger(
        workspaceHostRoot: tempRoot.path,
        sessionId: 'sess_loop',
        sink: FileAuditLogSink(workspaceHostRoot: tempRoot.path),
      );
      final processTable = KernelProcessTable();
      pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: const ResourceQuota(
          maxChildProcesses: 0,
          maxSyscallCountPerTurn: 10,
        ),
        namespace: VfsNamespace(workspaceHostRoot: tempRoot.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_loop',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'OS Rules',
            tools: <SyscallToolSchema>[
              SyscallToolSchema(
                name: 'sys_read_lines',
                description: 'Read lines',
                parametersJsonSchema: const <String, dynamic>{'type': 'object'},
              ),
            ],
          ),
        ),
      );
      processTable.registerProcess(pcb);
      gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
      );
      modelResolver = ModelResolver(startupModel: 'local-ollama/gemma4:12b');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test('executes multi-step tool call roundtrip strictly via SyscallGate keeping model fixed within turn', () async {
      final seenModelsInTurn = <String>[];
      var llmCallCount = 0;

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (execCtx) async {
            llmCallCount += 1;
            seenModelsInTurn.add(execCtx.args['model'] as String);
            if (llmCallCount == 1) {
              // Simulate an external attempt to change session model mid-turn;
              // the already-started turn MUST keep its resolved boundary model.
              modelResolver.setSessionModel('openrouter/openai/gpt-4o');
              return SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{
                  'content': '',
                  'thoughtText': 'Need to read foo.dart',
                  'toolCalls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'call_1',
                      'name': 'sys_read_lines',
                      'arguments': <String, dynamic>{'path': '/workspace/foo.dart'},
                    },
                  ],
                  'usage': const <String, dynamic>{
                    'promptTokens': 100,
                    'completionTokens': 20,
                    'cachedTokens': 0,
                    'durationMs': 50,
                  },
                },
              );
            }
            return SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{
                'content': 'Done reading foo.dart',
                'toolCalls': const <dynamic>[],
                'usage': const <String, dynamic>{
                  'promptTokens': 140,
                  'completionTokens': 12,
                  'cachedTokens': 90,
                  'durationMs': 40,
                },
              },
            );
          },
        ),
      );

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (execCtx) async {
            return SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{
                'path': execCtx.args['path'],
                'content': 'void main() {}',
              },
            );
          },
        ),
      );

      final agent = LeadAgent(
        pcb: pcb,
        syscallGate: gate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      final events = <AgentLoopEvent>[];
      final sub = agent.events.listen(events.add);
      addTearDown(() async {
        await sub.cancel();
        await agent.dispose();
      });

      final result = await agent.runTurn(
        userInput: 'Inspect foo.dart',
        dynamicContextSummary: 'jj status: clean',
      );

      expect(result.ok, isTrue);
      expect(result.finalText, equals('Done reading foo.dart'));
      expect(result.steps, equals(2));
      expect(result.toolCallsExecuted, equals(1));
      expect(result.model!.canonicalId, equals('local-ollama/gemma4:12b'));
      expect(
        seenModelsInTurn,
        equals(<String>[
          'local-ollama/gemma4:12b',
          'local-ollama/gemma4:12b',
        ]),
      );

      // Segment 1 contains: User -> Assistant(tool_call) -> ToolResult -> Assistant(final).
      expect(pcb.memory.historySegment.turns, hasLength(4));
      expect(pcb.memory.ephemeralSegment.currentUserInput, isNull);
      expect(pcb.memory.ephemeralSegment.dynamicContextSummary, isNull);

      expect(events.whereType<AgentTurnStartedEvent>(), hasLength(1));
      expect(events.whereType<AgentToolCallStartedEvent>(), hasLength(1));
      expect(events.whereType<AgentToolCallCompletedEvent>(), hasLength(1));
      expect(events.whereType<AgentTurnCompletedEvent>(), hasLength(1));

      // Next turn picks up the updated session model!
      final turn2 = await agent.runTurn(userInput: 'Follow up');
      expect(turn2.ok, isTrue);
      expect(turn2.model!.canonicalId, equals('openrouter/openai/gpt-4o'));
    });

    test('passes recoverable tool errors (EACCES) back to LLM and stops on EDQUOT', () async {
      var step = 0;
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async {
            step += 1;
            if (step == 1) {
              return SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{
                  'content': '',
                  'toolCalls': <Map<String, dynamic>>[
                    <String, dynamic>{
                      'id': 'c1',
                      'name': 'sys_read_lines',
                      'arguments': <String, dynamic>{'path': '/workspace/.env'},
                    },
                  ],
                  'usage': const <String, dynamic>{
                    'promptTokens': 50,
                    'completionTokens': 10,
                    'durationMs': 10,
                  },
                },
              );
            }
            return SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{
                'content': 'Cannot read protected .env',
                'toolCalls': const <dynamic>[],
                'usage': const <String, dynamic>{
                  'promptTokens': 80,
                  'completionTokens': 10,
                  'durationMs': 10,
                },
              },
            );
          },
        ),
      );

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (_) async => const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.eacces,
              reason: 'PROTECTED_INTERNAL_PATH',
              message: 'Access denied to .env',
              recoverable: true,
            ),
          ),
        ),
      );

      final agent = LeadAgent(
        pcb: pcb,
        syscallGate: gate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      addTearDown(agent.dispose);

      final recovered = await agent.runTurn(userInput: 'Read .env');
      expect(recovered.ok, isTrue);
      expect(recovered.finalText, equals('Cannot read protected .env'));
      final toolTurn = pcb.memory.historySegment.turns
          .whereType<CanonicalToolResultTurn>()
          .single;
      expect(toolTurn.isError, isTrue);
      expect(jsonDecode(toolTurn.content)['code'], equals('EACCES'));

      // Now test quota limit stop (maxSyscallCountPerTurn = 2).
      final lowQuotaPcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: const ResourceQuota(
          maxChildProcesses: 0,
          maxSyscallCountPerTurn: 2,
        ),
        namespace: pcb.namespace,
        memory: pcb.memory,
      );
      final lowQuotaTable = KernelProcessTable()..registerProcess(lowQuotaPcb);
      final lowQuotaGate = SyscallGate(
        processTable: lowQuotaTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
      );
      lowQuotaGate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async => SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{
              'content': '',
              'toolCalls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'loop',
                  'name': 'sys_read_lines',
                  'arguments': const <String, dynamic>{'path': '/workspace/a.dart'},
                },
              ],
              'usage': const <String, dynamic>{
                'promptTokens': 10,
                'completionTokens': 5,
                'durationMs': 5,
              },
            },
          ),
        ),
      );
      lowQuotaGate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (_) async => const SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{'content': 'ok'},
          ),
        ),
      );

      final quotaAgent = LeadAgent(
        pcb: lowQuotaPcb,
        syscallGate: lowQuotaGate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      addTearDown(quotaAgent.dispose);

      final quotaResult = await quotaAgent.runTurn(userInput: 'Loop until quota');
      expect(quotaResult.ok, isFalse);
      expect(quotaResult.error!.code, equals(SyscallErrorCode.edquot));
      expect(quotaResult.error!.reason, equals('SYSCALL_QUOTA_EXCEEDED'));
    });

    test('GreenTaskProcessRunner supports cancellation via cancelActiveTurn', () async {
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (execCtx) async {
            await execCtx.context.cancelToken?.onCancel;
            return const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.ecancelled,
                reason: 'CANCELLED',
                message: 'Cancelled',
                recoverable: true,
              ),
            );
          },
        ),
      );

      final runner = GreenTaskProcessRunner(
        leadAgent: LeadAgent(
          pcb: pcb,
          syscallGate: gate,
          capHandle: const CapHandle('cap_workspace_rw'),
          modelResolver: modelResolver,
        ),
      );
      addTearDown(runner.dispose);

      final future = runner.submitPrompt(userInput: 'Long running turn');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      runner.cancelActiveTurn('User cancelled');

      final res = await future;
      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.ecancelled));
      expect(pcb.state, equals(ProcessState.ready));
    });

    test('E3 structural boundary check: process_runner.dart has zero concrete driver or HTTP imports', () {
      final file = File(
        p.join(
          Directory.current.path,
          'packages',
          'agent_runtime',
          'lib',
          'src',
          'process_runner.dart',
        ),
      );
      final source = file.existsSync()
          ? file.readAsStringSync()
          : File(
              p.join('lib', 'src', 'process_runner.dart'),
            ).readAsStringSync();

      expect(source, isNot(contains('package:agent_drivers')));
      expect(source, isNot(contains('package:http')));
      expect(source, isNot(contains('dart:io')));
      expect(source, isNot(contains('OllamaDriver')));
      expect(source, isNot(contains('OpenRouterDriver')));
    });

    test('continues turn on recoverable: true EDQUOT (MAILBOX_FULL / INSUFFICIENT_PARENT_TOKEN_QUOTA)', () async {
      var llmStep = 0;
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async {
            llmStep += 1;
            if (llmStep == 1) {
              return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
                'content': '',
                'toolCalls': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'c1',
                    'name': 'sys_read_lines',
                    'arguments': <String, dynamic>{'path': '/workspace/a.txt'},
                  },
                ],
              });
            }
            return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
              'content': 'Recovered after recoverable EDQUOT.',
              'toolCalls': <Map<String, dynamic>>[],
            });
          },
        ),
      );
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (_) async => const SyscallResult<Map<String, dynamic>>.failure(
            SyscallError(
              code: SyscallErrorCode.edquot,
              reason: 'MAILBOX_FULL',
              message: 'Recipient mailbox is full.',
              recoverable: true,
            ),
          ),
        ),
      );

      final agent = LeadAgent(
        pcb: pcb,
        syscallGate: gate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      addTearDown(agent.dispose);

      final res = await agent.runTurn(userInput: 'Try sending message');
      expect(res.ok, isTrue);
      expect(res.steps, equals(2));
      expect(res.finalText, equals('Recovered after recoverable EDQUOT.'));

      final toolTurns = pcb.memory.historySegment.turns
          .whereType<CanonicalToolResultTurn>()
          .toList();
      expect(toolTurns.length, equals(1));
      expect(toolTurns.first.isError, isTrue);
      expect(toolTurns.first.content, contains('MAILBOX_FULL'));
    });

    test('backfills CanonicalToolResultTurn(isError: true) for unexecuted trailing toolCalls on fatal EDQUOT or ECANCELLED', () async {
      var toolCount = 0;
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async {
            return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
              'content': '',
              'toolCalls': <Map<String, dynamic>>[
                <String, dynamic>{
                  'id': 'c1',
                  'name': 'sys_read_lines',
                  'arguments': <String, dynamic>{'path': '/workspace/1.txt'},
                },
                <String, dynamic>{
                  'id': 'c2',
                  'name': 'sys_read_lines',
                  'arguments': <String, dynamic>{'path': '/workspace/2.txt'},
                },
                <String, dynamic>{
                  'id': 'c3',
                  'name': 'sys_read_lines',
                  'arguments': <String, dynamic>{'path': '/workspace/3.txt'},
                },
              ],
            });
          },
        ),
      );
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (_) async {
            toolCount += 1;
            return const SyscallResult<Map<String, dynamic>>.failure(
              SyscallError(
                code: SyscallErrorCode.edquot,
                reason: 'TOKEN_QUOTA_EXCEEDED',
                message: 'Process token budget exhausted.',
                recoverable: false,
              ),
            );
          },
        ),
      );

      final agent = LeadAgent(
        pcb: pcb,
        syscallGate: gate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      addTearDown(agent.dispose);

      final res = await agent.runTurn(userInput: 'Run 3 tools');
      expect(res.ok, isFalse);
      expect(res.error!.code, equals(SyscallErrorCode.edquot));
      expect(res.error!.recoverable, isFalse);
      expect(toolCount, equals(1));

      final assistantTurn = pcb.memory.historySegment.turns
          .whereType<CanonicalAssistantTurn>()
          .single;
      final toolResults = pcb.memory.historySegment.turns
          .whereType<CanonicalToolResultTurn>()
          .toList();

      expect(assistantTurn.toolCalls.length, equals(3));
      expect(toolResults.length, equals(3));
      for (var i = 0; i < 3; i++) {
        expect(
          toolResults[i].canonicalCallId,
          equals(assistantTurn.toolCalls[i].canonicalCallId),
        );
        expect(toolResults[i].isError, isTrue);
        expect(toolResults[i].content, contains('TOKEN_QUOTA_EXCEEDED'));
      }
    });

    test('awaits onTurnExitCleanup in finally on both normal completion and error exit', () async {
      var cleanupCount = 0;
      var cleanupCompletedBeforeReturn = false;

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async {
            return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
              'content': 'Done.',
              'toolCalls': <Map<String, dynamic>>[],
            });
          },
        ),
      );

      final agent = LeadAgent(
        pcb: pcb,
        syscallGate: gate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
        onTurnExitCleanup: () async {
          await Future<void>.delayed(const Duration(milliseconds: 25));
          cleanupCount += 1;
          cleanupCompletedBeforeReturn = true;
        },
      );
      addTearDown(agent.dispose);

      final res = await agent.runTurn(userInput: 'Hello');
      expect(res.ok, isTrue);
      expect(cleanupCompletedBeforeReturn, isTrue);
      expect(cleanupCount, equals(1));
    });

    test('injects Segment 2 budget warning at >=85% step or syscall threshold without mutating Segment 0/1 and clears on exit', () async {
      // Case A: Step threshold (maxStepsPerTurn = 10 -> steps 0..8 are < 0.85, step 9 is 0.90 >= 0.85).
      final observedDynamicSummaries = <String?>[];
      final initialPinned = pcb.memory.systemSegment.pinned;
      final stepPcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: const ResourceQuota(
          maxChildProcesses: 0,
          maxSyscallCountPerTurn: 100,
        ),
        namespace: pcb.namespace,
        memory: VirtualContextMemory(
          sessionId: 'sess_loop_step',
          systemInstruction: initialPinned,
        ),
      );
      final stepTable = KernelProcessTable()..registerProcess(stepPcb);
      final stepGate = SyscallGate(
        processTable: stepTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
      );
      var callIdx = 0;

      stepGate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async {
            observedDynamicSummaries.add(
              stepPcb.memory.ephemeralSegment.dynamicContextSummary,
            );
            callIdx += 1;
            if (callIdx < 10) {
              return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
                'content': '',
                'toolCalls': <Map<String, dynamic>>[
                  <String, dynamic>{
                    'id': 'tc_$callIdx',
                    'name': 'sys_read_lines',
                    'arguments': const <String, dynamic>{'path': '/workspace/a.dart'},
                  },
                ],
              });
            }
            return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
              'content': 'Wrapped up before limit.',
              'toolCalls': <Map<String, dynamic>>[],
            });
          },
        ),
      );
      stepGate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (_) async => const SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{'content': 'ok'},
          ),
        ),
      );

      final stepAgent = LeadAgent(
        pcb: stepPcb,
        syscallGate: stepGate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
        maxStepsPerTurn: 10,
      );
      addTearDown(stepAgent.dispose);

      final stepRes = await stepAgent.runTurn(userInput: 'Do 10 steps');
      expect(stepRes.ok, isTrue);
      expect(stepRes.finalText, equals('Wrapped up before limit.'));
      expect(observedDynamicSummaries.length, equals(10));
      for (var i = 0; i < 9; i++) {
        expect(observedDynamicSummaries[i], isNull);
      }
      expect(
        observedDynamicSummaries[9],
        contains('[Runtime Budget Warning] Approaching turn execution limit (steps: 9/10, syscalls: 18/100).'),
      );
      expect(stepPcb.memory.ephemeralSegment.dynamicContextSummary, isNull);
      expect(
        stepPcb.memory.systemSegment.pinned.instruction,
        equals(initialPinned.instruction),
      );
      expect(
        stepPcb.memory.historySegment.turns
            .whereType<CanonicalUserTurn>()
            .any((t) => t.text.contains('[Runtime Budget Warning]')),
        isFalse,
      );

      // Case B: Syscall threshold (maxStepsPerTurn = 64, maxSyscallCountPerTurn = 10).
      final syscallPcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: const ResourceQuota(
          maxChildProcesses: 0,
          maxSyscallCountPerTurn: 10,
        ),
        namespace: pcb.namespace,
        memory: VirtualContextMemory(
          sessionId: 'sess_loop_syscall',
          systemInstruction: initialPinned,
        ),
      );
      final syscallTable = KernelProcessTable()..registerProcess(syscallPcb);
      final syscallGate2 = SyscallGate(
        processTable: syscallTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
      );
      final syscallSummaries = <String?>[];
      var syscallStep = 0;
      syscallGate2.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async {
            syscallSummaries.add(
              syscallPcb.memory.ephemeralSegment.dynamicContextSummary,
            );
            syscallStep += 1;
            if (syscallStep == 1) {
              // 1 llm_chat + 8 read_lines = 9/10 syscalls (90% >= 85%).
              return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
                'content': '',
                'toolCalls': List<Map<String, dynamic>>.generate(
                  8,
                  (i) => <String, dynamic>{
                    'id': 'sc_$i',
                    'name': 'sys_read_lines',
                    'arguments': const <String, dynamic>{'path': '/workspace/a.dart'},
                  },
                ),
              });
            }
            return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
              'content': 'Done after syscall warning.',
              'toolCalls': <Map<String, dynamic>>[],
            });
          },
        ),
      );
      syscallGate2.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (_) async => const SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{'content': 'ok'},
          ),
        ),
      );

      final syscallAgent = LeadAgent(
        pcb: syscallPcb,
        syscallGate: syscallGate2,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      addTearDown(syscallAgent.dispose);

      final syscallRes = await syscallAgent.runTurn(userInput: 'Burst syscalls');
      expect(syscallRes.ok, isTrue);
      expect(syscallSummaries.length, equals(2));
      expect(syscallSummaries[0], isNull);
      expect(
        syscallSummaries[1],
        contains('[Runtime Budget Warning] Approaching turn execution limit (steps: 1/64, syscalls: 9/10).'),
      );
      expect(syscallPcb.memory.ephemeralSegment.dynamicContextSummary, isNull);
    });

    test('aggregates cachedTokens and cacheWriteTokens across all ReAct steps [D-601]', () async {
      Future<AgentTurnResult> runScenario(
        List<({int prompt, int? cached, int? cacheWrite})> stepUsages,
      ) async {
        final testPcb = ProcessControlBlock(
          pid: 1,
          name: 'lead-agent',
          ring: ProtectionRing.ring2,
          cspace: CapabilityTable.stage1LeadAgent(),
          quota: const ResourceQuota(
            maxChildProcesses: 0,
            maxSyscallCountPerTurn: 20,
          ),
          namespace: pcb.namespace,
          memory: VirtualContextMemory(
            sessionId: 'sess_d601',
            systemInstruction: pcb.memory.systemSegment.pinned,
          ),
        );
        final table = KernelProcessTable()..registerProcess(testPcb);
        final localGate = SyscallGate(
          processTable: table,
          approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
          ioCapper: IoPayloadCapper(
            workspaceHostRoot: tempRoot.path,
            config: const IoCapConfig(),
          ),
          auditLogger: auditLogger,
        );
        var stepIdx = 0;
        localGate.registerSyscall(
          SyscallDefinition(
            name: 'sys_llm_chat',
            requiredRight: CapRight.llmInfer,
            kind: 'other',
            applyIoCap: false,
            handler: (_) async {
              final u = stepUsages[stepIdx];
              stepIdx += 1;
              final isLast = stepIdx >= stepUsages.length;
              return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
                'content': isLast ? 'Final answer' : '',
                'toolCalls': isLast
                    ? const <dynamic>[]
                    : <Map<String, dynamic>>[
                        <String, dynamic>{
                          'id': 'tc_$stepIdx',
                          'name': 'sys_read_lines',
                          'arguments': const <String, dynamic>{
                            'path': '/workspace/a.dart',
                          },
                        },
                      ],
                'usage': <String, dynamic>{
                  'promptTokens': u.prompt,
                  'completionTokens': 10,
                  if (u.cached != null) 'cachedTokens': u.cached,
                  if (u.cacheWrite != null) 'cacheWriteTokens': u.cacheWrite,
                  'durationMs': 15,
                },
              });
            },
          ),
        );
        localGate.registerSyscall(
          SyscallDefinition(
            name: 'sys_read_lines',
            requiredRight: CapRight.read,
            kind: 'read',
            handler: (_) async =>
                const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'content': 'ok'},
            ),
          ),
        );
        final agent = LeadAgent(
          pcb: testPcb,
          syscallGate: localGate,
          capHandle: const CapHandle('cap_workspace_rw'),
          modelResolver: modelResolver,
        );
        addTearDown(agent.dispose);
        return agent.runTurn(userInput: 'Run telemetry scenario');
      }

      // Case 1: Single step (non-null)
      final single = await runScenario(const [
        (prompt: 1000, cached: 800, cacheWrite: 0),
      ]);
      expect(single.ok, isTrue);
      expect(single.usage!.promptTokens, equals(1000));
      expect(single.usage!.cachedTokens, equals(800));
      expect(single.usage!.cacheWriteTokens, equals(0));
      expect(single.usage!.cacheHitRate, equals(0.8));

      // Case 2: Multi-step (all non-null)
      final multi = await runScenario(const [
        (prompt: 5000, cached: 0, cacheWrite: 4800),
        (prompt: 6000, cached: 4800, cacheWrite: 0),
        (prompt: 7000, cached: 5800, cacheWrite: 0),
      ]);
      expect(multi.ok, isTrue);
      expect(multi.usage!.promptTokens, equals(18000));
      expect(multi.usage!.cachedTokens, equals(10600));
      expect(multi.usage!.cacheWriteTokens, equals(4800));
      expect(multi.usage!.cacheHitRate, equals(0.5889));

      // Case 3: Partial null across steps (e.g. Gemini implicit caching)
      final partialNull = await runScenario(const [
        (prompt: 5000, cached: null, cacheWrite: null),
        (prompt: 6000, cached: 4000, cacheWrite: null),
        (prompt: 7000, cached: null, cacheWrite: null),
      ]);
      expect(partialNull.ok, isTrue);
      expect(partialNull.usage!.promptTokens, equals(18000));
      expect(partialNull.usage!.cachedTokens, equals(4000));
      expect(partialNull.usage!.cacheWriteTokens, isNull);
      expect(partialNull.usage!.cacheHitRate, equals(0.2222));

      // Case 4: All null across steps
      final allNull = await runScenario(const [
        (prompt: 1000, cached: null, cacheWrite: null),
        (prompt: 1200, cached: null, cacheWrite: null),
      ]);
      expect(allNull.ok, isTrue);
      expect(allNull.usage!.promptTokens, equals(2200));
      expect(allNull.usage!.cachedTokens, isNull);
      expect(allNull.usage!.cacheWriteTokens, isNull);
      expect(allNull.usage!.cacheHitRate, isNull);

      // Case 5: promptTokens == 0 and cachedTokens == 0
      final zeroPrompt = await runScenario(const [
        (prompt: 0, cached: 0, cacheWrite: 0),
      ]);
      expect(zeroPrompt.ok, isTrue);
      expect(zeroPrompt.usage!.promptTokens, equals(0));
      expect(zeroPrompt.usage!.cachedTokens, equals(0));
      expect(zeroPrompt.usage!.cacheWriteTokens, equals(0));
      expect(zeroPrompt.usage!.cacheHitRate, isNull);
    });

    test('preserves wire Prefix across Step 1 -> Step 2 with dynamicContextSummary and excludes pageDirectorySummary from Segment 1 [D-606]', () async {
      const projector = CanonicalIrProjector();
      final projectedPrompts = <ProjectedPrompt>[];
      var step = 0;

      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_llm_chat',
          requiredRight: CapRight.llmInfer,
          kind: 'other',
          applyIoCap: false,
          handler: (_) async {
            projectedPrompts.add(
              projector.project(
                pcb.memory,
                targetProvider: LlmProviderId.openRouter.id,
                targetModel: 'anthropic/claude-haiku-4.5',
              ),
            );
            step += 1;
            if (step == 1) {
              return SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
                'content': '',
                'toolCalls': <Map<String, dynamic>>[
                  const <String, dynamic>{
                    'id': 'c1',
                    'name': 'sys_read_lines',
                    'arguments': <String, dynamic>{'path': '/workspace/foo.dart'},
                  },
                ],
                'usage': const <String, dynamic>{
                  'promptTokens': 200,
                  'completionTokens': 20,
                  'durationMs': 10,
                },
              });
            }
            return const SyscallResult<Map<String, dynamic>>.success(<String, dynamic>{
              'content': 'Done',
              'toolCalls': <dynamic>[],
              'usage': <String, dynamic>{
                'promptTokens': 260,
                'completionTokens': 15,
                'durationMs': 10,
              },
            });
          },
        ),
      );
      gate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (_) async =>
              const SyscallResult<Map<String, dynamic>>.success(
            <String, dynamic>{'content': 'line 1'},
          ),
        ),
      );

      final agent = LeadAgent(
        pcb: pcb,
        syscallGate: gate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      addTearDown(agent.dispose);

      // Part 1: Non-empty dynamicContextSummary -> Step 1 wire user message == Step 2 Segment 1 user message.
      final res1 = await agent.runTurn(
        userInput: 'Inspect foo.dart',
        dynamicContextSummary: '  [Workspace Context]\njj status: clean  ',
      );
      expect(res1.ok, isTrue);
      expect(projectedPrompts, hasLength(2));

      final step1UserMsg = projectedPrompts[0]
          .messages
          .firstWhere((m) => m.role == ProjectedRole.user)
          .content;
      final step2UserMsg = projectedPrompts[1]
          .messages
          .firstWhere((m) => m.role == ProjectedRole.user)
          .content;
      expect(
        step1UserMsg,
        equals('[Workspace Context]\njj status: clean\n\nInspect foo.dart'),
      );
      expect(step2UserMsg, equals(step1UserMsg));
      expect(
        (pcb.memory.historySegment.turns.first as CanonicalUserTurn).text,
        equals(step1UserMsg),
      );

      // Part 2: pageDirectorySummary MUST NOT be committed into Segment 1.
      step = 0;
      projectedPrompts.clear();
      pcb.memory.ephemeralSegment.pageDirectorySummary =
          '[Context Page Directory]\n- pg_1: /workspace/old.dart (evicted)';

      final res2 = await agent.runTurn(
        userInput: 'Second turn prompt',
        dynamicContextSummary: '[Dynamic Summary Turn 2]',
      );
      expect(res2.ok, isTrue);
      final userTurns =
          pcb.memory.historySegment.turns.whereType<CanonicalUserTurn>().toList();
      expect(userTurns, hasLength(2));
      expect(
        userTurns[1].text,
        equals('[Dynamic Summary Turn 2]\n\nSecond turn prompt'),
      );
      expect(userTurns[1].text, isNot(contains('[Context Page Directory]')));
      expect(
        pcb.memory.ephemeralSegment.pageDirectorySummary,
        contains('[Context Page Directory]'),
      );

      // Part 3: Whitespace-only dynamicContextSummary commits baseInput unchanged.
      step = 0;
      pcb.memory.ephemeralSegment.pageDirectorySummary = null;
      final res3 = await agent.runTurn(
        userInput: 'Plain prompt',
        dynamicContextSummary: '   \n\t  ',
      );
      expect(res3.ok, isTrue);
      final userTurnsAfter3 =
          pcb.memory.historySegment.turns.whereType<CanonicalUserTurn>().toList();
      expect(userTurnsAfter3.last.text, equals('Plain prompt'));
    });

    test('maintains strictly monotonic Prefix across 6-step ReAct with STALE Clean Page and Case A pre-existing STALE [D-1101]', () async {
      final capturedPrompts = <ProjectedPrompt>[];
      var isFileStale = false;
      var step = 0;

      final fakeDriver = _CaptureLlmDriver(
        providerId: LlmProviderId.openRouter,
        onChat: (req) {
          capturedPrompts.add(req.prompt);
          step += 1;
          if (step == 1) {
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'c_read',
                  name: 'sys_read_lines',
                  arguments: const <String, dynamic>{'path': '/workspace/app.dart'},
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 500,
                completionTokens: 20,
                durationMs: 10,
              ),
            );
          }
          if (step == 2) {
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'c_edit',
                  name: 'sys_edit_block',
                  arguments: const <String, dynamic>{'path': '/workspace/app.dart'},
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 600,
                completionTokens: 20,
                durationMs: 10,
              ),
            );
          }
          if (step >= 3 && step <= 5) {
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'c_noop_$step',
                  name: 'sys_read_lines',
                  arguments: <String, dynamic>{'path': '/workspace/other_$step.dart'},
                ),
              ],
              usage: LlmUsageTelemetry(
                promptTokens: 600 + step * 50,
                completionTokens: 20,
                durationMs: 10,
              ),
            );
          }
          return LlmChatResponse(
            content: 'Completed 6-step ReAct turn.',
            usage: const LlmUsageTelemetry(
              promptTokens: 900,
              completionTokens: 20,
              durationMs: 10,
            ),
          );
        },
      );

      final router = LlmRouter(
        drivers: <LlmProviderId, LlmDriver>{
          LlmProviderId.openRouter: fakeDriver,
        },
      );

      final freshnessChecker = _ToggleFreshnessChecker(
        check: (pages) {
          final out = <String, PageFreshnessStatus>{};
          for (final pg in pages) {
            if (pg.cleanSource?.virtualPath == '/workspace/app.dart' &&
                isFileStale) {
              out[pg.pageId] = PageFreshnessStatus.stale;
            } else {
              out[pg.pageId] = PageFreshnessStatus.fresh;
            }
          }
          return out;
        },
      );

      // Use dedicated PCB + SyscallGate with sufficient maxSyscallCountPerTurn for 6-step ReAct (11 syscalls).
      final localTable = KernelProcessTable();
      final localPcb = ProcessControlBlock(
        pid: 1,
        name: 'lead-agent-d1101',
        ring: ProtectionRing.ring2,
        cspace: CapabilityTable.stage1LeadAgent(),
        quota: ResourceQuota.stage1Default,
        namespace: VfsNamespace(workspaceHostRoot: tempRoot.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_loop',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'OS Rules',
            tools: <SyscallToolSchema>[
              SyscallToolSchema(
                name: 'sys_read_lines',
                description: 'Read lines',
                parametersJsonSchema: const <String, dynamic>{'type': 'object'},
              ),
              SyscallToolSchema(
                name: 'sys_edit_block',
                description: 'Edit block',
                parametersJsonSchema: const <String, dynamic>{'type': 'object'},
              ),
            ],
          ),
        ),
      );
      localTable.registerProcess(localPcb);
      final localGate = SyscallGate(
        processTable: localTable,
        approvalGate: ApprovalGate(handler: PolicyApprovalHandler.alwaysAllow()),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: tempRoot.path,
          config: const IoCapConfig(),
        ),
        auditLogger: auditLogger,
      );

      localGate.registerSyscall(
        buildLlmChatSyscallDefinition(
          router: router,
          auditLogger: auditLogger,
          freshnessChecker: freshnessChecker,
        ),
      );

      String? appPageId;
      localGate.registerSyscall(
        SyscallDefinition(
          name: 'sys_read_lines',
          requiredRight: CapRight.read,
          kind: 'read',
          handler: (ctx) async {
            final path = ctx.args['path'] as String;
            if (path == '/workspace/app.dart') {
              return SyscallResult<Map<String, dynamic>>.success(
                <String, dynamic>{
                  'path': path,
                  'startLine': 1,
                  'endLine': 1,
                  'sha256': 'aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa',
                  'content': 'void main() {}',
                },
              );
            }
            return SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'path': path, 'content': 'other content'},
            );
          },
        ),
      );
      localGate.registerSyscall(
        SyscallDefinition(
          name: 'sys_edit_block',
          requiredRight: CapRight.writeCow,
          kind: 'edit',
          handler: (_) async {
            isFileStale = true;
            return const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'edited': true},
            );
          },
        ),
      );

      modelResolver.setSessionModel('openrouter/amazon/ergo-1.0');
      final agent = LeadAgent(
        pcb: localPcb,
        syscallGate: localGate,
        capHandle: const CapHandle('cap_workspace_rw'),
        modelResolver: modelResolver,
      );
      addTearDown(agent.dispose);

      final res = await agent.runTurn(userInput: 'Read, edit, and verify app.dart');
      expect(res.ok, isTrue, reason: '${res.error}');
      expect(capturedPrompts, hasLength(6));

      appPageId = localPcb.memory.pageTable.cleanPages
          .firstWhere((p) => p.cleanSource?.virtualPath == '/workspace/app.dart')
          .pageId;
      expect(localPcb.memory.pageTable.stalePagesCount, equals(1));

      // Verify strict byte-for-byte monotonic prefix across all 6 steps.
      for (var k = 0; k < capturedPrompts.length - 1; k++) {
        final prev = capturedPrompts[k].messages;
        final next = capturedPrompts[k + 1].messages;
        expect(
          next.length,
          greaterThan(prev.length),
          reason: 'Step ${k + 2} should grow strictly past Step ${k + 1}',
        );
        for (var i = 0; i < prev.length; i++) {
          expect(next[i].role, equals(prev[i].role), reason: 'step $k -> ${k + 1} msg[$i].role');
          expect(next[i].content, equals(prev[i].content), reason: 'step $k -> ${k + 1} msg[$i].content');
          expect(next[i].toolCallId, equals(prev[i].toolCallId));
          expect(next[i].toolName, equals(prev[i].toolName));
          expect(next[i].toolCalls.length, equals(prev[i].toolCalls.length));
          for (var t = 0; t < prev[i].toolCalls.length; t++) {
            expect(next[i].toolCalls[t].id, equals(prev[i].toolCalls[t].id));
            expect(next[i].toolCalls[t].name, equals(prev[i].toolCalls[t].name));
            expect(next[i].toolCalls[t].arguments, equals(prev[i].toolCalls[t].arguments));
          }
        }
      }

      // Verify [Context Page Directory Update] with appPageId was delivered exactly once (on Step 3).
      final step3NoticeCount = capturedPrompts[2]
          .messages
          .where((m) => m.content.contains('[Context Page Directory Update]'))
          .length;
      final step6NoticeCount = capturedPrompts[5]
          .messages
          .where((m) => m.content.contains('[Context Page Directory Update]'))
          .length;
      expect(step3NoticeCount, equals(1));
      expect(step6NoticeCount, equals(1));
      expect(
        capturedPrompts[2]
            .messages
            .any((m) => m.content.contains(appPageId!)),
        isTrue,
      );

      // Verify llm_io.jsonl recorded stalePagesCount == 1 from Step 3 onward.
      await auditLogger.flush();
      final auditLines = File(auditLogger.llmIoLogPath).readAsLinesSync();
      expect(auditLines, hasLength(6));
      final rec3 = jsonDecode(auditLines[2]) as Map<String, dynamic>;
      expect(rec3['stalePagesCount'], equals(1));

      // Case A (pre-existing STALE before Step 1 of a new turn): Step 1 -> Step 2 prefix exact match.
      localPcb.memory.clearNotifiedPageDirectoryStates();
      capturedPrompts.clear();
      step = 4; // Step 1 of turn 2 calls sys_read_lines (step==5), Step 2 returns final text (step==6).
      final resTurn2 = await agent.runTurn(
        userInput: 'Follow-up turn with pre-existing stale page',
        dynamicContextSummary: '[Turn 2 Context]',
      );
      expect(resTurn2.ok, isTrue);
      expect(capturedPrompts, hasLength(2));
      final t2s1 = capturedPrompts[0].messages;
      final t2s2 = capturedPrompts[1].messages;
      expect(t2s2.length, greaterThan(t2s1.length));
      for (var i = 0; i < t2s1.length; i++) {
        expect(t2s2[i].role, equals(t2s1[i].role));
        expect(t2s2[i].content, equals(t2s1[i].content));
      }
      expect(
        t2s1.last.content,
        contains('[Context Page Directory Update]'),
      );
    });
  });
}

class _CaptureLlmDriver implements LlmDriver {
  _CaptureLlmDriver({
    required this.providerId,
    required this.onChat,
  });

  @override
  final LlmProviderId providerId;
  final LlmChatResponse Function(LlmChatRequest request) onChat;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final resp = onChat(request);
    if (resp.content.isNotEmpty) {
      yield LlmTextDelta(resp.content);
    }
    for (final tc in resp.toolCalls) {
      yield LlmToolCallEvent(tc);
    }
    yield LlmDoneEvent(resp);
  }
}

class _ToggleFreshnessChecker implements PageFreshnessChecker {
  _ToggleFreshnessChecker({required this.check});

  final Map<String, PageFreshnessStatus> Function(Iterable<ContextPage> pages)
      check;

  @override
  Future<Map<String, PageFreshnessStatus>> checkFreshness(
    Iterable<ContextPage> cleanPages, {
    ProcessControlBlock? pcb,
  }) async =>
      check(cleanPages);
}
