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
}
