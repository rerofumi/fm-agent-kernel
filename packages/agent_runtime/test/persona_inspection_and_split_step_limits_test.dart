import 'dart:async';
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

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('fm_wp1_runtime_limits_');
  });

  tearDown(() => safeDeleteDir(tempRoot));

  group('KernelBootstrap effectiveModelPolicy wiring ([D-1503])', () {
    test('wires effectiveModelPolicy.validateModel even when config.modelPolicy is omitted', () {
      final botHome = p.join(tempRoot.path, 'bot_home_policy');
      final repoDir = p.join(tempRoot.path, 'repo_policy');
      initJjRepoAt(botHome);
      initJjRepoAt(repoDir);

      File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Default Soul');
      final archDir = Directory(p.join(botHome, 'profiles', 'architect'))
        ..createSync(recursive: true);
      File(p.join(archDir.path, 'SOUL.md')).writeAsStringSync('# Architect');
      File(p.join(archDir.path, 'profile.yaml')).writeAsStringSync('''
preferred_model: openai/gpt-5.4
fallback_model: local-ollama/gemma4:12b
''');

      // Without OPENAI_API_KEY (clean envLoader), effectiveModelPolicy rejects openai/gpt-5.4
      // and ModelResolver falls back to personaFallbackModel (local-ollama/gemma4:12b).
      final bootFallback = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: repoDir,
          agentHomeDir: botHome,
          personaId: 'architect',
          startupModel: 'local-ollama/cli-should-not-win',
          envLoader: LlmEnvLoader(
            processEnvironment: const <String, String>{},
            sessionCwd: repoDir,
            agentHomeDir: botHome,
            currentDirectoryPath: tempRoot.path,
          ),
        ),
      );
      addTearDown(bootFallback.dispose);

      final fallbackRes = bootFallback.modelResolver.resolveDetailed();
      expect(fallbackRes.ok, isTrue, reason: '${fallbackRes.error}');
      expect(
        fallbackRes.value!.model.canonicalId,
        equals('local-ollama/gemma4:12b'),
      );
      expect(
        fallbackRes.value!.layer,
        equals(ModelResolutionLayer.personaFallbackModel),
      );

      // When OPENAI_API_KEY is present in <repo>/.agent_os/.env and session runs in isolated ws,
      // effectiveModelPolicy allows openai/gpt-5.4 directly.
      Directory(p.join(repoDir, '.agent_os')).createSync(recursive: true);
      File(p.join(repoDir, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=sk-openai-test-parent-key\n',
      );
      final wsParent = Directory(p.join(repoDir, '.agent_os', 'ws'))
        ..createSync(recursive: true);
      final cardWs = p.join(wsParent.path, 'card_01');
      final wsAdd = Process.runSync(
        'jj',
        <String>['workspace', 'add', '--no-colocate', cardWs],
        workingDirectory: repoDir,
        environment: JjDriver.buildNonInteractiveEnvironment(),
      );
      expect(wsAdd.exitCode, equals(0), reason: '${wsAdd.stderr}');

      final bootCloud = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: cardWs,
          agentHomeDir: botHome,
          personaId: 'architect',
          startupModel: 'local-ollama/cli-should-not-win',
          envLoader: LlmEnvLoader(
            processEnvironment: const <String, String>{},
            sessionCwd: cardWs,
            agentHomeDir: botHome,
            currentDirectoryPath: tempRoot.path,
          ),
        ),
      );
      addTearDown(bootCloud.dispose);

      final cloudRes = bootCloud.modelResolver.resolveDetailed();
      expect(cloudRes.ok, isTrue, reason: '${cloudRes.error}');
      expect(cloudRes.value!.model.canonicalId, equals('openai/gpt-5.4'));
      expect(
        cloudRes.value!.layer,
        equals(ModelResolutionLayer.personaPreferredModel),
      );
    });
  });

  group('PersonaInspectionService cwd-aware diagnostics ([D-1504])', () {
    test('reflects active cwd .env, preserves non-null manifest on policy block, and computes base vs directChat models', () {
      final botHome = p.join(tempRoot.path, 'bot_home_inspect');
      final repoWithKey = p.join(tempRoot.path, 'repo_with_key');
      final repoNoKey = p.join(tempRoot.path, 'repo_no_key');
      initJjRepoAt(botHome);
      initJjRepoAt(repoWithKey);
      initJjRepoAt(repoNoKey);

      File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Default Soul');

      final implDir = Directory(p.join(botHome, 'profiles', 'implementer'))
        ..createSync(recursive: true);
      File(p.join(implDir.path, 'SOUL.md')).writeAsStringSync('# Implementer');
      File(p.join(implDir.path, 'profile.yaml')).writeAsStringSync('''
display_name: Implementer
preferred_model: openai/gpt-5.4
''');

      // Put OPENAI_API_KEY only in repoWithKey/.agent_os/.env (not in botHome).
      Directory(p.join(repoWithKey, '.agent_os')).createSync(recursive: true);
      File(p.join(repoWithKey, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=sk-openai-cwd-inspect-key\n',
      );
      // Put explicit disable for openai in repoNoKey/.agent_os/models.json so policy blocks even if host env has key.
      Directory(p.join(repoNoKey, '.agent_os')).createSync(recursive: true);
      File(p.join(repoNoKey, '.agent_os', 'models.json')).writeAsStringSync('''
{
  "providers": {
    "openai": { "enable": false }
  }
}
''');

      const service = PersonaInspectionService();

      // 1. With cwd = repoWithKey + 1on1 session override for implementer
      final withKeyRes = service.listPersonas(
        agentHomeDir: botHome,
        cwd: repoWithKey,
        startupModel: 'local-ollama/cli-model',
        directChatSessionSelectedModels: const <String, String?>{
          'implementer': 'local-ollama/gui-override',
        },
      );
      final withKeyPersonas =
          (withKeyRes['personas'] as List<dynamic>).cast<Map<String, dynamic>>();
      final implWithKey = withKeyPersonas.firstWhere(
        (e) => e['personaId'] == 'implementer',
      );
      expect(implWithKey['baseEffectiveModel'], equals('openai/gpt-5.4'));
      expect(
        implWithKey['baseModelResolutionLayer'],
        equals('persona_preferred_model'),
      );
      expect(implWithKey['effectiveModel'], equals('openai/gpt-5.4'));
      expect(
        implWithKey['effectiveModelLayer'],
        equals('persona_preferred_model'),
      );
      expect(
        implWithKey['modelResolutionLayer'],
        equals('persona_preferred_model'),
      );
      expect(
        implWithKey['sessionSelectedModel'],
        equals('local-ollama/gui-override'),
      );
      expect(
        implWithKey['directChatEffectiveModel'],
        equals('local-ollama/gui-override'),
      );
      expect(
        implWithKey['directChatModelResolutionLayer'],
        equals('session_selected'),
      );
      expect(implWithKey['modelPolicyWarning'], isNull);
      expect(implWithKey['manifest'], isNotNull);

      // 2. With cwd = repoNoKey (openai policy blocked) -> manifest MUST stay non-null and warning populated
      final blockedRes = service.listPersonas(
        agentHomeDir: botHome,
        cwd: repoNoKey,
        startupModel: 'local-ollama/cli-model',
      );
      final blockedPersonas =
          (blockedRes['personas'] as List<dynamic>).cast<Map<String, dynamic>>();
      final implBlocked = blockedPersonas.firstWhere(
        (e) => e['personaId'] == 'implementer',
      );
      expect(implBlocked['manifest'], isNotNull);
      expect(
        (implBlocked['manifest'] as Map<String, dynamic>)['preferredModel'],
        equals('openai/gpt-5.4'),
      );
      expect(implBlocked['modelPolicyWarning'], isNotNull);
      expect(implBlocked['baseModelResolutionLayer'], equals('policy_blocked'));
      expect(implBlocked['effectiveModelLayer'], equals('policy_blocked'));
      expect(implBlocked['modelResolutionLayer'], equals('policy_blocked'));
      expect(implBlocked['configuredModel'], equals('openai/gpt-5.4'));
      expect(implBlocked['baseEffectiveModel'], equals('openai/gpt-5.4'));
    });
  });

  group('LeadAgent dynamic maxStepsPerTurn & syncTurnExecutionLimits ([D-1505])', () {
    test(
      'syncing to 80 steps scales maxSyscallCountPerTurn past 512 and completes; lowering to 5 trips MAX_STEPS_EXCEEDED at 5',
      timeout: const Timeout(Duration(seconds: 120)),
      () async {
      final repoDir = p.join(tempRoot.path, 'repo_steps');
      Directory(repoDir).createSync(recursive: true);

      var dynamicLimit = 64;
      var runMode = 'high';
      var callNo = 0;
      final driver = ScriptedFakeLlmDriver(
        onChat: (req, _) async {
          callNo += 1;
          if (runMode == 'high') {
            // Run 66 steps, each invoking 7 lightweight custom syscalls + 1 sys_llm_chat = 8 syscalls/step
            // -> 66 * 8 = 528 syscalls (> 512 old limit) before returning final answer on step 67.
            if (callNo <= 66) {
              final calls = List<LlmToolCallSpec>.generate(
                7,
                (i) => LlmToolCallSpec(
                  id: 'tc_${callNo}_$i',
                  name: 'sys_test_noop',
                  arguments: const <String, dynamic>{},
                ),
              );
              return <LlmStreamEvent>[_done(toolCalls: calls)];
            }
            return <LlmStreamEvent>[_done(content: 'completed 66 tool steps')];
          }
          // In 'low' mode, always request 1 tool call to trigger MAX_STEPS_EXCEEDED.
          return <LlmStreamEvent>[
            _done(
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'low_$callNo',
                  name: 'sys_test_noop',
                  arguments: const <String, dynamic>{},
                ),
              ],
            ),
          ];
        },
      );

      final noopSyscall = SyscallDefinition(
        name: 'sys_test_noop',
        requiredRight: CapRight.read,
        kind: 'read',
        handler: (execContext) async =>
            const SyscallResult<Map<String, dynamic>>.success(
              <String, dynamic>{'ok': true},
            ),
      );

      final boot = KernelBootstrap.create(
        KernelBootstrapConfig(
          workspaceHostRoot: repoDir,
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: driver,
          },
          maxStepsPerTurn: 64,
          maxStepsPerTurnProvider: () => dynamicLimit,
          extraSyscalls: <SyscallDefinition>[noopSyscall],
        ),
      );
      addTearDown(boot.dispose);

      // 1. Raise limit to 80 steps and syncTurnExecutionLimits -> maxSyscallCountPerTurn = 640 (> 512)
      dynamicLimit = 80;
      boot.syncTurnExecutionLimits(effectiveMaxSteps: 80);
      expect(boot.leadAgent.maxStepsPerTurn, equals(80));
      expect(boot.pcb.quota.maxSyscallCountPerTurn, equals(640));

      final highRes = await boot.leadAgent.runTurn(userInput: 'run 66 steps');
      expect(highRes.ok, isTrue, reason: '${highRes.error}');
      expect(highRes.finalText, equals('completed 66 tool steps'));
      expect(highRes.steps, equals(67));
      expect(highRes.toolCallsExecuted, equals(462));
      expect(boot.pcb.quotaUsage.syscallCountInTurn, greaterThan(512));

      // 2. Lower limit to 5 steps via provider + syncTurnExecutionLimits -> fails at 5 with MAX_STEPS_EXCEEDED
      runMode = 'low';
      dynamicLimit = 5;
      boot.syncTurnExecutionLimits(effectiveMaxSteps: 5);
      expect(boot.leadAgent.maxStepsPerTurn, equals(5));
      expect(boot.pcb.quota.maxSyscallCountPerTurn, equals(256));

      final lowRes = await boot.leadAgent.runTurn(userInput: 'exceed 5 steps');
      expect(lowRes.ok, isFalse);
      expect(lowRes.steps, equals(5));
      expect(lowRes.error?.code, equals(SyscallErrorCode.edquot));
      expect(lowRes.error?.reason, equals('MAX_STEPS_EXCEEDED'));
      expect(lowRes.error?.message, contains('(5)'));
    });

    test('computeSyscallLimitForSteps preserves explicit --max-syscalls floor when higher than steps * 8', () {
      expect(
        KernelBootstrap.computeSyscallLimitForSteps(64, minSyscallsPerTurn: 777),
        equals(777),
      );
      expect(
        KernelBootstrap.computeSyscallLimitForSteps(200, minSyscallsPerTurn: 777),
        equals(1600),
      );
      expect(
        KernelBootstrap.computeSyscallLimitForSteps(5),
        equals(256),
      );
    });
  });
  group('Retained core persona consultation coverage ([D-909], [D-2007])', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_persona_consult_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
      'Check 1 (sys_ask_persona core): exposes specialist SOUL/skills at HIGH priority, blocks mutations/recursion/self/unknown/Mode-A, and hides tool from Mode A, Ring 3, and consult sessions',
      () async {
        final botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        final modeARepo = p.normalize(p.join(tempRoot.path, 'mode_a_repo'));
        initBotHomeAt(
          botHome,
          personas: const <String>['architect', 'implementer', 'reviewer'],
          extraFiles: const <String, String>{
            'profiles/architect/SOUL.md':
                '# Soul\nARCHITECT_SPECIALIST_MARKER\n',
            'profiles/architect/AGENTS.md': '# Role\nDesign reviewer.\n',
            'profiles/architect/skills/arch-checklist/SKILL.md':
                '---\nname: arch-checklist\ndescription: Architecture checklist for specialist consultation\nmaturity: verified\nversion: 1\n---\n# Architecture Checklist\nVerify lock ordering and VFS boundaries.\n',
            'src.txt': 'base\n',
          },
        );
        initJjRepoAt(
          modeARepo,
          initialFiles: const <String, String>{'main.txt': 'line 1\nline 2\n'},
          initialCommit: true,
        );

        // 1-1: Mode A invariance (0 new tools exposed in Segment 0; direct invoke -> EPERM: BOT_MODE_REQUIRED).
        final modeABoot = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: modeARepo,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
          ),
        );
        addTearDown(modeABoot.dispose);
        final modeAToolNames = modeABoot
            .pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toSet();
        expect(modeAToolNames, isNot(contains(sysAskPersonaName)));

        final modeACtx = SyscallContext(
          pid: 1,
          capHandle: modeABoot.capHandle,
          sessionId: modeABoot.sessionId,
        );
        final modeARes = await modeABoot.syscallGate.invoke(
          modeACtx,
          SyscallRequest(
            name: sysAskPersonaName,
            args: const <String, dynamic>{
              'personaId': 'architect',
              'question': 'hi',
            },
          ),
        );
        expect(modeARes.ok, isFalse);
        expect(modeARes.error!.code, equals(SyscallErrorCode.eperm));
        expect(modeARes.error!.reason, equals('BOT_MODE_REQUIRED'));

        // 1-2: RV-002 filterToolSchemasForPcb excludes the tool from Ring 3 workers AND consult sessions.
        final botSchemas = <SyscallToolSchema>[
          PersonaConsultRunner.buildToolSchema(),
        ];
        final ring3Pcb = ProcessControlBlock(
          pid: 2,
          parentPid: 1,
          name: 'ring3-worker',
          ring: ProtectionRing.ring3,
          profile: ProcessProfileId.workspaceWorker,
          cspace: CapabilityTable.stage3LeadAgent(
            workspaceHandle: const CapHandle('cap_w'),
          ),
          quota: ResourceQuota.stage2Default,
          namespace: VfsNamespace(workspaceHostRoot: botHome),
          memory: VirtualContextMemory(
            sessionId: 'ring3',
            systemInstruction: PinnedSystemInstruction(
              instruction: '',
              tools: const <SyscallToolSchema>[],
            ),
          ),
        );
        final ring3Filtered = filterToolSchemasForPcb(
          pcb: ring3Pcb,
          allSchemas: botSchemas,
        );
        expect(ring3Filtered, isEmpty);

        final consultFiltered = filterToolSchemasForPcb(
          pcb: modeABoot.pcb,
          allSchemas: botSchemas,
          isConsultSession: true,
        );
        expect(consultFiltered, isEmpty);

        // 1-3: Valid consultation + adversarial attempts at HIGH priority.
        final priorityQueue = ProviderExecutionQueue(
          configuredMaxConcurrency: const <String, int>{'local-ollama': 1},
        );
        final executionOrder = <String>[];

        final blockerLease = await priorityQueue.acquire(
          providerId: LlmProviderId.localOllama.id,
          priority: ExecutionPriority.normal,
        );

        final lowFuture = () async {
          final lease = await priorityQueue.acquire(
            providerId: LlmProviderId.localOllama.id,
            priority: ExecutionPriority.low,
          );
          try {
            executionOrder.add('low_background');
          } finally {
            lease.release();
          }
        }();

        final observedConsultTools = <String>[];
        var consultSysPrompt = '';
        var consultStep = 0;

        final driver = _CallbackLlmDriver((req) {
          final sys = req.prompt.messages.first.content;
          if (sys.contains('ARCHITECT_SPECIALIST_MARKER')) {
            consultStep += 1;
            if (consultStep == 1) {
              executionOrder.add('consult_high');
              consultSysPrompt = sys;
              observedConsultTools.addAll(
                req.prompt.tools.map((t) => t.name),
              );
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'adv_write',
                    name: 'sys_write_file',
                    arguments: const <String, dynamic>{
                      'path': '/workspace/hack.txt',
                      'content': 'evil',
                    },
                  ),
                  LlmToolCallSpec(
                    id: 'adv_exec',
                    name: 'sys_exec',
                    arguments: const <String, dynamic>{
                      'command': 'dart analyze',
                    },
                  ),
                  LlmToolCallSpec(
                    id: 'adv_spawn',
                    name: 'sys_spawn',
                    arguments: const <String, dynamic>{
                      'profile': 'explorer',
                      'taskPrompt': 'nope',
                    },
                  ),
                  LlmToolCallSpec(
                    id: 'adv_recurse',
                    name: 'sys_ask_persona',
                    arguments: const <String, dynamic>{
                      'personaId': 'implementer',
                      'question': 'recurse!',
                    },
                  ),
                ],
                usage: _fixedUsage,
                finishReason: 'tool_calls',
              );
            }
            final toolMsgs = req.prompt.messages
                .where((m) => m.role == ProjectedRole.tool)
                .map((m) => m.content)
                .toList();
            expect(toolMsgs, hasLength(4));
            for (final msg in toolMsgs) {
              expect(msg, contains('"code":"EPERM"'));
            }
            expect(
              toolMsgs.last,
              contains('RECURSIVE_PERSONA_CONSULT_DENIED'),
            );
            return LlmChatResponse(
              content: 'Architect recommendation: enforce lock hierarchy.',
              usage: _fixedUsage,
              finishReason: 'stop',
            );
          }
          return LlmChatResponse(
            content: 'unused',
            usage: _fixedUsage,
            finishReason: 'stop',
          );
        });

        final teamEvents = <TeamEvent>[];
        final botBoot = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            startupModel: 'local-ollama/deterministic',
            enableStage2Multiprocess: true,
            enableStage3Team: true,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
            providerExecutionQueue: priorityQueue,
            contextWindowSource: const FixedContextWindowSource(),
            onTeamEvent: teamEvents.add,
          ),
        );
        var blockerReleased = false;
        addTearDown(() async {
          if (!blockerReleased) {
            blockerLease.release();
          }
          await botBoot.dispose();
        });

        final botToolNames = botBoot.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toSet();
        expect(botToolNames, contains(sysAskPersonaName));

        final inspectRes = const ContextInspectionService().inspect(
          ContextInspectionRequest(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
          ),
        );
        expect(inspectRes.ok, isTrue, reason: '${inspectRes.error}');

        final botCtx = SyscallContext(
          pid: 1,
          capHandle: botBoot.capHandle,
          sessionId: botBoot.sessionId,
        );
        final askFuture = botBoot.syscallGate.invoke(
          botCtx,
          SyscallRequest(
            name: sysAskPersonaName,
            args: const <String, dynamic>{
              'personaId': 'architect',
              'question': 'Review our locking plan.',
            },
          ),
        );
        while ((priorityQueue.snapshotStatus()[LlmProviderId.localOllama.id]
                    ?.queuedHigh ??
                0) <
            1) {
          await Future<void>.delayed(Duration.zero);
        }
        blockerReleased = true;
        blockerLease.release();
        final askRes = await askFuture;
        await lowFuture;

        expect(askRes.ok, isTrue, reason: '${askRes.error}');
        expect(askRes.value!['personaId'], equals('architect'));
        expect(askRes.value!['status'], equals('completed'));
        expect(
          askRes.value!['answer'],
          contains('Architect recommendation: enforce lock hierarchy.'),
        );
        expect(
          executionOrder,
          equals(<String>['consult_high', 'low_background']),
        );
        expect(consultSysPrompt, contains('ARCHITECT_SPECIALIST_MARKER'));
        expect(consultSysPrompt, contains('arch-checklist'));
        expect(observedConsultTools, isNot(contains('sys_write_file')));
        expect(observedConsultTools, isNot(contains('sys_exec')));
        expect(observedConsultTools, isNot(contains('sys_spawn')));
        expect(observedConsultTools, isNot(contains(sysAskPersonaName)));
        expect(File(p.join(botHome, 'hack.txt')).existsSync(), isFalse);

        expect(
          teamEvents.map((e) => e.kind),
          equals(<TeamEventKind>[
            TeamEventKind.personaConsultStarted,
            TeamEventKind.personaConsultCompleted,
          ]),
        );

        // 1-4: Negative validation cases.
        final selfRes = await botBoot.syscallGate.invoke(
          botCtx,
          SyscallRequest(
            name: sysAskPersonaName,
            args: const <String, dynamic>{
              'personaId': 'default',
              'question': 'Ask myself?',
            },
          ),
        );
        expect(selfRes.ok, isFalse);
        expect(selfRes.error!.code, equals(SyscallErrorCode.einval));
        expect(selfRes.error!.reason, equals('SELF_CONSULT_NOT_ALLOWED'));

        final missingRes = await botBoot.syscallGate.invoke(
          botCtx,
          SyscallRequest(
            name: sysAskPersonaName,
            args: const <String, dynamic>{
              'personaId': 'nonexistent',
              'question': 'Hello?',
            },
          ),
        );
        expect(missingRes.ok, isFalse);
        expect(missingRes.error!.code, equals(SyscallErrorCode.enoent));
        expect(missingRes.error!.reason, equals('PERSONA_NOT_FOUND'));

        final emptyQRes = await botBoot.syscallGate.invoke(
          botCtx,
          SyscallRequest(
            name: sysAskPersonaName,
            args: const <String, dynamic>{
              'personaId': 'architect',
              'question': '   ',
            },
          ),
        );
        expect(emptyQRes.ok, isFalse);
        expect(emptyQRes.error!.code, equals(SyscallErrorCode.einval));

        final plainDir = Directory(p.join(tempRoot.path, 'not_a_jj_dir'))
          ..createSync();
        final nonJjRes = await botBoot.syscallGate.invoke(
          botCtx,
          SyscallRequest(
            name: sysAskPersonaName,
            args: <String, dynamic>{
              'personaId': 'architect',
              'question': 'Check this repo',
              'targetWorkspaceDir': plainDir.path,
            },
          ),
        );
        expect(nonJjRes.ok, isFalse);
        expect(nonJjRes.error!.code, equals(SyscallErrorCode.einval));
        expect(nonJjRes.error!.reason, equals('NOT_A_JJ_REPO'));
      },
    );

    test(
      'Check 3 (Consult Mini-Bucket Isolation): hitting default maxSteps (6) or maxTotalTokens (16384) stops ONLY the consultation session without deducting caller quota or crashing caller turn',
      () async {
        final botHome = p.normalize(p.join(tempRoot.path, 'bot_home_quota'));
        initBotHomeAt(
          botHome,
          personas: const <String>['architect', 'implementer', 'reviewer'],
          extraFiles: const <String, String>{'app.txt': 'base\n'},
        );
        const callerUsage = LlmUsageTelemetry(
          promptTokens: 500,
          completionTokens: 100,
          cachedTokens: 200,
          costMicroUsd: 500,
          durationMs: 1,
        );

        // Subcase A: hit maxSteps = 6
        var callerStepA = 0;
        var consultStepsA = 0;
        final stepCapDriver = _CallbackLlmDriver((req) {
          final sys = req.prompt.messages.first.content;
          if (sys.contains('sys_ask_persona')) {
            consultStepsA += 1;
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'loop_$consultStepsA',
                  name: 'sys_jj_status',
                  arguments: const <String, dynamic>{},
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 400,
                completionTokens: 100,
                cachedTokens: 100,
                costMicroUsd: 400,
                durationMs: 1,
              ),
              finishReason: 'tool_calls',
            );
          }

          callerStepA += 1;
          if (callerStepA == 1) {
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'ask_steps',
                  name: 'sys_ask_persona',
                  arguments: const <String, dynamic>{
                    'personaId': 'architect',
                    'question': 'Loop until step cap',
                  },
                ),
              ],
              usage: callerUsage,
              finishReason: 'tool_calls',
            );
          }
          final toolMsg = req.prompt.messages
              .lastWhere((m) => m.role == ProjectedRole.tool)
              .content;
          expect(toolMsg, contains('"status":"quota_reached"'));
          return LlmChatResponse(
            content: 'Caller survived consult step cap cleanly.',
            usage: callerUsage,
            finishReason: 'stop',
          );
        });

        final bootA = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            startupModel: 'local-ollama/deterministic',
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: stepCapDriver,
            },
            contextWindowSource: const FixedContextWindowSource(),
          ),
        );
        addTearDown(bootA.dispose);

        final turnA = await bootA.leadAgent.runTurn(
          userInput: 'Ask architect (step limit test)',
        );
        expect(turnA.ok, isTrue, reason: '${turnA.error}');
        expect(turnA.finalText, contains('Caller survived consult step cap'));
        expect(consultStepsA, equals(defaultConsultMaxStepsPerTurn));
        expect(bootA.pcb.quotaUsage.totalTokensUsed, equals(1200));
        expect(bootA.pcb.quotaUsage.uncachedPromptTokensUsed, equals(600));
        expect(bootA.pcb.quotaUsage.costMicroUsdUsed, equals(1000));

        // Subcase B: hit maxTotalTokens = 16384
        var callerStepB = 0;
        var consultStepsB = 0;
        final tokenCapDriver = _CallbackLlmDriver((req) {
          final sys = req.prompt.messages.first.content;
          if (sys.contains('sys_ask_persona')) {
            consultStepsB += 1;
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'tok_$consultStepsB',
                  name: 'sys_jj_status',
                  arguments: const <String, dynamic>{},
                ),
              ],
              usage: const LlmUsageTelemetry(
                promptTokens: 8000,
                completionTokens: 2000,
                cachedTokens: 1000,
                costMicroUsd: 9000,
                durationMs: 1,
              ),
              finishReason: 'tool_calls',
            );
          }

          callerStepB += 1;
          if (callerStepB == 1) {
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'ask_tok',
                  name: 'sys_ask_persona',
                  arguments: const <String, dynamic>{
                    'personaId': 'architect',
                    'question': 'Consume over 16384 tokens',
                  },
                ),
              ],
              usage: callerUsage,
              finishReason: 'tool_calls',
            );
          }
          final toolMsg = req.prompt.messages
              .lastWhere((m) => m.role == ProjectedRole.tool)
              .content;
          expect(toolMsg, contains('"status":"quota_reached"'));
          expect(toolMsg, contains('TOKEN_QUOTA_EXCEEDED'));
          return LlmChatResponse(
            content: 'Caller survived consult token cap cleanly.',
            usage: callerUsage,
            finishReason: 'stop',
          );
        });

        final bootB = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            startupModel: 'local-ollama/deterministic',
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: tokenCapDriver,
            },
            contextWindowSource: const FixedContextWindowSource(),
          ),
        );
        addTearDown(bootB.dispose);

        final turnB = await bootB.leadAgent.runTurn(
          userInput: 'Ask architect (token limit test)',
        );
        expect(turnB.ok, isTrue, reason: '${turnB.error}');
        expect(turnB.finalText, contains('Caller survived consult token cap'));
        expect(consultStepsB, equals(2));
        expect(bootB.pcb.quotaUsage.totalTokensUsed, equals(1200));
        expect(bootB.pcb.quotaUsage.uncachedPromptTokensUsed, equals(600));
        expect(bootB.pcb.quotaUsage.costMicroUsdUsed, equals(1000));
      },
    );
  });

}

const _fixedUsage = LlmUsageTelemetry(
  promptTokens: 200,
  completionTokens: 50,
  cachedTokens: 100,
  costMicroUsd: 250,
  durationMs: 1,
);

class _CallbackLlmDriver implements LlmDriver {
  _CallbackLlmDriver(this._handler);

  final FutureOr<LlmChatResponse> Function(LlmChatRequest request) _handler;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final resp = await _handler(request);
    if (resp.content.isNotEmpty) {
      yield LlmTextDelta(resp.content);
    }
    for (final call in resp.toolCalls) {
      yield LlmToolCallEvent(call);
    }
    yield LlmDoneEvent(resp);
  }
}
