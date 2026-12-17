import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _NoOpSyscallHook extends BaseSyscallHook {
  @override
  String get name => 'noop_test_hook';
}

void main() {
  group('KernelBootstrapConfig.deriveChildSession ([D-1917])', () {
    KernelBootstrapConfig buildRichParentConfig() {
      final repoLockRegistry = JjRepositoryLockRegistry();
      final queue = ProviderExecutionQueue();
      final modelPolicy = ModelPolicy(
        config: ModelsConfig(),
        envLoader: LlmEnvLoader(),
      );
      final execPolicy = ExecPolicyConfig();
      DateTime fakeClock() => DateTime.utc(2026, 12, 17, 12, 0, 0);

      return KernelBootstrapConfig(
        workspaceHostRoot: '/tmp/parent_ws',
        agentHomeDir: '/tmp/bot_home',
        personaId: 'lead',
        sessionId: 'parent-session-1',
        sessionUuid: 'uuid-parent-1',
        jjWorkspaceName: 'ws-parent',
        jjWorkspaceRoot: '/tmp/parent_ws_jj',
        jjExecutable: 'jj-custom',
        startupModel: 'openai/gpt-5.4',
        startupFallbackModel: 'gemini/gemini-2.5-pro',
        startupReasoningEffort: 'high',
        localOllamaBaseUrl: 'http://127.0.0.1:11434',
        ollamaCloudBaseUrl: 'https://ollama-cloud.example',
        openRouterBaseUrl: 'https://openrouter.example',
        openAiBaseUrl: 'https://openai.example',
        geminiBaseUrl: 'https://gemini.example',
        nousPortalBaseUrl: 'https://nous.example',
        openAiCompatBaseUrl: 'https://compat.example',
        keepAlive: '30m',
        requestTimeout: const Duration(seconds: 90),
        modelPolicy: modelPolicy,
        execPolicy: execPolicy,
        enableStage2Multiprocess: true,
        enableStage3Team: true,
        enableStructuredStopSyscalls: true,
        isGroupChatSession: true,
        executionPriority: ExecutionPriority.normal,
        maxStepsPerTurn: 120,
        maxStepsPerTurnProvider: () => 120,
        skillsDirs: const <String>['/tmp/skills_a', '/tmp/skills_b'],
        skillsDirEnv: '/tmp/skills_env',
        mcpServers: <McpServerSpec>[
          McpServerSpec(name: 'demo', command: 'echo'),
        ],
        repoLockRegistry: repoLockRegistry,
        providerExecutionQueue: queue,
        hooks: <SyscallHook>[_NoOpSyscallHook()],
        onLlmStreamEvent: (_, _, _) {},
        onProcessLlmStreamEvent: (_, _, _, {pid = 1}) {},
        onPagingReport: (_, {pid = 1}) {},
        clock: fakeClock,
      );
    }

    test('personaConsult inherits all 7 provider URLs & runtime infra while clearing startupReasoningEffort and parent hooks', () {
      final parent = buildRichParentConfig();
      final consult = parent.deriveChildSession(
        kind: DerivedSessionKind.personaConsult,
        personaId: 'security_expert',
        quota: const ResourceQuota(
          maxTotalTokens: 16000,
          maxSyscallCountPerTurn: 12,
        ),
        maxStepsPerTurn: 6,
      );

      // All 7 provider URLs and modelRuntime infra inherited automatically.
      expect(consult.localOllamaBaseUrl, parent.localOllamaBaseUrl);
      expect(consult.ollamaCloudBaseUrl, parent.ollamaCloudBaseUrl);
      expect(consult.openRouterBaseUrl, parent.openRouterBaseUrl);
      expect(consult.openAiBaseUrl, parent.openAiBaseUrl);
      expect(consult.geminiBaseUrl, parent.geminiBaseUrl);
      expect(consult.nousPortalBaseUrl, parent.nousPortalBaseUrl);
      expect(consult.openAiCompatBaseUrl, parent.openAiCompatBaseUrl);
      expect(consult.startupModel, parent.startupModel);
      expect(consult.startupFallbackModel, parent.startupFallbackModel);
      expect(consult.keepAlive, parent.keepAlive);
      expect(consult.requestTimeout, parent.requestTimeout);
      expect(consult.modelPolicy, same(parent.modelPolicy));

      // [D-1007] special rule: startupReasoningEffort MUST be cleared for personaConsult.
      expect(consult.startupReasoningEffort, isNull);

      // Shared daemon infra inherited.
      expect(consult.repoLockRegistry, same(parent.repoLockRegistry));
      expect(
        consult.providerExecutionQueue,
        same(parent.providerExecutionQueue),
      );
      expect(consult.jjExecutable, parent.jjExecutable);
      expect(consult.skillsDirs, parent.skillsDirs);
      expect(consult.skillsDirEnv, parent.skillsDirEnv);
      expect(consult.execPolicy, same(parent.execPolicy));
      expect(consult.clock, same(parent.clock));

      // Consult-specific isolation & enforced policies.
      expect(consult.personaId, 'security_expert');
      expect(consult.isConsultSession, isTrue);
      expect(consult.isGroupChatSession, isFalse);
      expect(consult.enableStage2Multiprocess, isFalse);
      expect(consult.enableStage3Team, isFalse);
      expect(consult.enableStructuredStopSyscalls, isFalse);
      expect(consult.executionPriority, ExecutionPriority.high);
      expect(consult.maxStepsPerTurn, 6);
      expect(consult.maxStepsPerTurnProvider, isNull);
      expect(consult.mcpServers, isEmpty);

      // Parent mutable session state cleanly reset.
      expect(consult.sessionId, isNull);
      expect(consult.sessionUuid, isNull);
      expect(consult.jjWorkspaceName, isNull);
      expect(consult.jjWorkspaceRoot, isNull);
      expect(consult.initialJjTxContext, isNull);
      expect(consult.hooks, isEmpty);
      expect(consult.llmHooks, isEmpty);
      expect(consult.txHooks, isEmpty);
      expect(consult.onLlmStreamEvent, isNull);
      expect(consult.onProcessLlmStreamEvent, isNull);
      expect(consult.onPagingReport, isNull);
    });

    test('retrospective inherits all 7 provider URLs, sets low priority and Stage 1, and isolates hooks/MCP', () {
      final parent = buildRichParentConfig();
      final retro = parent.deriveChildSession(
        kind: DerivedSessionKind.retrospective,
        workspaceHostRoot: '/tmp/ws-retro-1',
        jjWorkspaceName: 'ws-retro-1',
        jjWorkspaceRoot: '/tmp/ws-retro-1',
      );

      expect(retro.openAiBaseUrl, parent.openAiBaseUrl);
      expect(retro.geminiBaseUrl, parent.geminiBaseUrl);
      expect(retro.nousPortalBaseUrl, parent.nousPortalBaseUrl);
      expect(retro.startupReasoningEffort, 'high');
      expect(retro.runPhaseOverride, SessionRunPhase.retrospective);
      expect(retro.executionPriority, ExecutionPriority.low);
      expect(retro.enableStage2Multiprocess, isFalse);
      expect(retro.enableStage3Team, isFalse);
      expect(retro.isConsultSession, isFalse);
      expect(retro.isGroupChatSession, isFalse);
      expect(retro.hooks, isEmpty);
      expect(retro.mcpServers, isEmpty);
      expect(retro.jjWorkspaceName, 'ws-retro-1');
    });

    test('cardExecution inherits stage/MCP/runtime URLs while applying card overrides and resetting hooks', () {
      final parent = buildRichParentConfig();
      final cardCfg = parent.deriveChildSession(
        kind: DerivedSessionKind.cardExecution,
        personaId: 'coder',
        jjWorkspaceName: 'ws-card-01',
        jjWorkspaceRoot: '/tmp/ws-card-01',
        maxStepsPerTurn: 200,
      );

      expect(cardCfg.openRouterBaseUrl, parent.openRouterBaseUrl);
      expect(cardCfg.openAiCompatBaseUrl, parent.openAiCompatBaseUrl);
      expect(cardCfg.startupReasoningEffort, 'high');
      expect(cardCfg.enableStage2Multiprocess, isTrue);
      expect(cardCfg.enableStage3Team, isTrue);
      expect(cardCfg.mcpServers, hasLength(1));
      expect(cardCfg.executionPriority, ExecutionPriority.normal);
      expect(cardCfg.maxStepsPerTurn, 200);
      expect(cardCfg.maxStepsPerTurnProvider, isNull);
      expect(cardCfg.hooks, isEmpty);
      expect(cardCfg.onLlmStreamEvent, isNull);
    });
  });

  group('WorkspaceScopedRegistry ([D-1917])', () {
    test('normalizes mixed slashes and Windows case consistently', () {
      final tempDir = Directory.systemTemp.createTempSync('ws_scoped_reg_');
      addTearDown(() => tempDir.deleteSync(recursive: true));

      final subA = p.join(tempDir.path, 'SubDir', 'Repo');
      final subB = '${tempDir.path}/SubDir//Repo/.';
      final keyA = WorkspaceScopedRegistry.normalizePathKey(subA);
      final keyB = WorkspaceScopedRegistry.normalizePathKey(subB);
      expect(keyA, equals(keyB));

      if (Platform.isWindows) {
        final upperKey =
            WorkspaceScopedRegistry.normalizePathKey(subA.toUpperCase());
        final lowerKey =
            WorkspaceScopedRegistry.normalizePathKey(subA.toLowerCase());
        expect(upperKey, equals(lowerKey));
      }

      // Scoped keys match BoardCoordinatorRegistry.scopeKey and SharedBoardCoordinatorRegistry.homeKey.
      expect(
        BoardCoordinatorRegistry.scopeKey(
          agentHomeDir: subA,
          targetWorkspaceDir: tempDir.path,
        ),
        equals(WorkspaceScopedRegistry.scopedKey(subA, prefix: 'bot')),
      );
      expect(
        BoardCoordinatorRegistry.scopeKey(
          targetWorkspaceDir: subA,
        ),
        equals(WorkspaceScopedRegistry.scopedKey(subA, prefix: 'mode_a')),
      );
      expect(
        SharedBoardCoordinatorRegistry.homeKey(subA),
        equals(WorkspaceScopedRegistry.normalizePathKey(subA)),
      );
    });

    test('resolveJjCanonicalStore falls back safely for missing/non-jj paths and supports getOrCreate/disposeAll', () async {
      final missingPath = p.join(
        Directory.systemTemp.path,
        'non_existent_jj_repo_1917_test',
      );
      final fallbackKey = WorkspaceScopedRegistry.normalizePathKey(
        missingPath,
        resolveJjCanonicalStore: true,
      );
      expect(
        fallbackKey,
        equals(WorkspaceScopedRegistry.normalizePathKey(missingPath)),
      );

      final registry = WorkspaceScopedRegistry<String>();
      var accessCount = 0;
      var createCount = 0;
      final v1 = registry.getOrCreate(
        fallbackKey,
        () {
          createCount += 1;
          return 'instance-1';
        },
        onAccess: (_) => accessCount += 1,
      );
      final v2 = registry.getOrCreate(
        fallbackKey,
        () {
          createCount += 1;
          return 'instance-2';
        },
        onAccess: (_) => accessCount += 1,
      );

      expect(v1, 'instance-1');
      expect(v2, 'instance-1');
      expect(createCount, 1);
      expect(accessCount, 1);
      expect(registry.values, equals(<String>['instance-1']));

      final disposed = <String>[];
      await registry.disposeAll((value) {
        disposed.add(value);
      });
      expect(disposed, equals(<String>['instance-1']));
      expect(registry.isEmpty, isTrue);
    });
  });

  group('DrainableAsyncQueue & IdleWaiterGroup ([D-1917])', () {
    test('serializes tasks within the same lane, runs distinct lanes concurrently, and waits for chained enqueues', () async {
      final queue = DrainableAsyncQueue();
      final order = <String>[];
      final laneAGate = Completer<void>();
      final laneBStarted = Completer<void>();

      final f1 = queue.enqueueInLane<void>('laneA', () async {
        order.add('A1-start');
        await laneAGate.future;
        order.add('A1-end');
        // Enqueue a chained follow-up task during completion.
        unawaited(
          queue.enqueueInLane<void>('laneA', () async {
            order.add('A3-chained');
          }),
        );
      });
      final f2 = queue.enqueueInLane<void>('laneA', () async {
        order.add('A2');
      });
      final fB = queue.enqueueInLane<void>('laneB', () async {
        order.add('B1');
        laneBStarted.complete();
      });

      // laneB executes concurrently while laneA is blocked on laneAGate.
      await laneBStarted.future.timeout(const Duration(seconds: 2));
      expect(order, contains('B1'));
      expect(order, isNot(contains('A2')));

      final idleFuture = queue.waitForIdle(timeout: const Duration(seconds: 5));
      laneAGate.complete();
      await Future.wait<void>(<Future<void>>[f1, f2, fB, idleFuture]);

      expect(queue.isIdle, isTrue);
      expect(
        order.where((e) => e.startsWith('A')).toList(),
        equals(<String>['A1-start', 'A1-end', 'A2', 'A3-chained']),
      );
    });

    test('waitForIdle timeout removes waiter (zero leak) and closeAllWaiters unblocks shutdown', () async {
      final queue = DrainableAsyncQueue();
      final blocker = Completer<void>();

      unawaited(
        queue.enqueueInLane<void>('blocked', () => blocker.future),
      );
      await Future<void>.delayed(Duration.zero);
      expect(queue.isIdle, isFalse);

      await expectLater(
        queue.waitForIdle(timeout: const Duration(milliseconds: 30)),
        throwsA(isA<TimeoutException>()),
      );
      // Waiter must be cleaned up on timeout (zero memory leak).
      expect(queue.pendingWaiterCount, 0);

      // closeAllWaiters immediately unblocks pending waitForIdle.
      final shutdownWait = queue.waitForIdle(timeout: const Duration(seconds: 2));
      await Future<void>.delayed(Duration.zero);
      expect(queue.pendingWaiterCount, 1);
      queue.closeAllWaiters();
      await shutdownWait;
      expect(queue.pendingWaiterCount, 0);

      blocker.complete();
    });
  });
}
