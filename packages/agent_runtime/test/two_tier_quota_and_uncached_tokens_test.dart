import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void _runJjSync(String dirPath, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $dirPath (${res.exitCode}): ${res.stderr}',
    );
  }
}

void _initBotHome(String botHomePath) {
  Directory(botHomePath).createSync(recursive: true);
  _runJjSync(botHomePath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP4 Quota'],
  );
  _runJjSync(
    botHomePath,
    const <String>['config', 'set', '--repo', 'user.email', 'quota@example.com'],
  );
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot Lead.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  for (final id in const <String>['architect', 'implementer', 'reviewer']) {
    final dir = Directory(p.join(botHomePath, 'profiles', id))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\nPersona $id\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Role\n$id\n');
  }
  File(p.join(botHomePath, 'app.txt')).writeAsStringSync('base\n');
  _runJjSync(botHomePath, const <String>['commit', '-m', '[genesis:default] init']);
}

void _safeDeleteDir(Directory dir) {
  if (!dir.existsSync()) {
    return;
  }
  for (var i = 0; i < 6; i++) {
    try {
      dir.deleteSync(recursive: true);
      return;
    } on FileSystemException {
      sleep(const Duration(milliseconds: 60));
    }
  }
}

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

class _FixedContextWindowSource implements ContextWindowSource {
  @override
  Future<ContextWindowSpec> resolve(
    ModelIdentifier model, {
    bool forceRefreshPs = false,
  }) async =>
      const ContextWindowSpec(contextWindowTokens: 65536);
}

class _NoopRetroExecutor implements RetrospectiveJobExecutor {
  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.noop,
      noopReason: 'test_noop',
    );
  }
}

void main() {
  group(
    'Two-Tier Execution Budget, Consult Mini-Bucket & uncachedPromptTokens ([D-907], [D-908], REQ-03, TA-P4-04)',
    () {
      late Directory tempRoot;
      late String botHome;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp4_quota_');
        botHome = p.normalize(p.join(tempRoot.path, 'bot_home'));
        _initBotHome(botHome);
      });

      tearDown(() {
        _safeDeleteDir(tempRoot);
      });

      test(
        'Check 1 (Coordinator Zero Deduction): dispatching & completing 2 cards charges ONLY each CardBudget with exact arithmetic equality while charging 0 to Root Coordinator',
        () async {
          const coordUsage = LlmUsageTelemetry(
            promptTokens: 1000,
            completionTokens: 200,
            cachedTokens: 400, // uncached = 600, total = 1200
            costMicroUsd: 1000,
            durationMs: 1,
          );
          const cardStepUsage = LlmUsageTelemetry(
            promptTokens: 2000,
            completionTokens: 500,
            cachedTokens: 1200, // uncached = 800, total = 2500
            costMicroUsd: 3000,
            durationMs: 1,
          );

          var rootStep = 0;
          final cardSteps = <String, int>{};

          final driver = _CallbackLlmDriver((req) {
            final sys = req.prompt.messages.first.content;
            final userMsgs = req.prompt.messages
                .where((m) => m.role == ProjectedRole.user)
                .toList();
            final firstUser = userMsgs.isNotEmpty ? userMsgs.first.content : '';

            if (sys.contains('Persona implementer')) {
              final cardId =
                  firstUser.contains('card_a') ? 'card_a' : 'card_b';
              final step = (cardSteps[cardId] ?? 0) + 1;
              cardSteps[cardId] = step;
              if (step == 1) {
                return LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_${cardId}_1',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/$cardId.txt',
                        'content': 'implemented $cardId\n',
                      },
                    ),
                  ],
                  usage: cardStepUsage,
                  finishReason: 'tool_calls',
                );
              }
              return LlmChatResponse(
                content: 'Card implemented cleanly.',
                usage: cardStepUsage,
                finishReason: 'stop',
              );
            }

            // Root coordinator ('default')
            rootStep += 1;
            if (rootStep == 1) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'disp_a',
                    name: 'sys_dispatch_card',
                    arguments: const <String, dynamic>{
                      'cardId': 'card_a',
                      'title': 'Implement Alpha',
                      'description': 'Write card_a.txt',
                      'acceptanceCriteria': 'card_a.txt exists',
                      'assigneePersonaId': 'implementer',
                      'autoStart': true,
                    },
                  ),
                  LlmToolCallSpec(
                    id: 'disp_b',
                    name: 'sys_dispatch_card',
                    arguments: const <String, dynamic>{
                      'cardId': 'card_b',
                      'title': 'Implement Beta',
                      'description': 'Write card_b.txt',
                      'acceptanceCriteria': 'card_b.txt exists',
                      'assigneePersonaId': 'implementer',
                      'autoStart': true,
                    },
                  ),
                ],
                usage: coordUsage,
                finishReason: 'tool_calls',
              );
            }
            return LlmChatResponse(
              content: 'Dispatched card_a and card_b.',
              usage: coordUsage,
              finishReason: 'stop',
            );
          });

          final providerQueue = ProviderExecutionQueue();
          final repoLocks = JjRepositoryLockRegistry();
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: _NoopRetroExecutor(),
          );
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
          );
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLocks,
            actorSessionManager: actorManager,
            jobScheduler: scheduler,
          );
          actorManager.defaultCustomizeConfig = (base) => KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                sessionUuid: base.sessionUuid,
                startupModel: 'local-ollama/deterministic',
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
                contextWindowSource: _FixedContextWindowSource(),
                repoLockRegistry: repoLocks,
                providerExecutionQueue: providerQueue,
                hooks: base.hooks,
                boardCoordinator: coord,
                stackedTaskManager: coord.stackedTaskManager,
              );

          addTearDown(() async {
            await coord.dispose();
            await actorManager.dispose();
            await scheduler.dispose();
          });

          final openRoot = await actorManager.openOrRestoreSession(
            cwd: botHome,
            agentHomeDir: botHome,
            personaId: 'default',
            contextId: 'chat:main',
          );
          expect(openRoot.ok, isTrue, reason: '${openRoot.error}');
          final rootSession = openRoot.value!.session;

          final turnRes = await actorManager.runPrompt(
            sessionId: rootSession.sessionId,
            userInput: 'Dispatch card_a and card_b.',
          );
          expect(turnRes.ok, isTrue, reason: '${turnRes.error}');
          expect(turnRes.value!.turnResult.ok, isTrue);

          await coord.waitForIdle(timeout: const Duration(seconds: 30));

          // Exact arithmetic equality: Root coordinator charged ONLY its own 2 steps (0 from cards!).
          expect(rootStep, equals(2));
          expect(rootSession.bootstrap.pcb.quotaUsage.totalTokensUsed, equals(2400));
          expect(
            rootSession.bootstrap.pcb.quotaUsage.uncachedPromptTokensUsed,
            equals(1200),
          );
          expect(rootSession.bootstrap.pcb.quotaUsage.costMicroUsdUsed, equals(2000));

          // Each persisted card.md recorded its own exact 2-step arithmetic sum.
          for (final id in const <String>['card_a', 'card_b']) {
            final loaded = await coord.store.load(id);
            expect(loaded.ok, isTrue, reason: '${loaded.error}');
            final card = loaded.value!;
            expect(card.state, equals(BoardCardState.review));
            expect(card.budget.consumedTotalTokens, equals(5000));
            expect(card.budget.consumedUncachedPromptTokens, equals(1600));
            expect(card.budget.consumedCostMicroUsd, equals(6000));
          }
        },
      );

      test(
        'Check 2 (Tier 1 Card + Ring 3 WorkspaceWorker QuotaLedger Conservation): parent + child actual usage settles cleanly into CardBudget and enforces remaining ceiling on child',
        () async {
          const parentStepUsage = LlmUsageTelemetry(
            promptTokens: 2000,
            completionTokens: 500,
            cachedTokens: 1200, // uncached = 800, total = 2500
            costMicroUsd: 3000,
            durationMs: 1,
          );
          const childStepUsage = LlmUsageTelemetry(
            promptTokens: 1000,
            completionTokens: 500,
            cachedTokens: 600, // uncached = 400, total = 1500
            costMicroUsd: 2000,
            durationMs: 1,
          );

          var parentSteps = 0;
          var childSteps = 0;

          final driver = _CallbackLlmDriver((req) {
            final sys = req.prompt.messages.first.content;
            if (sys.contains('Ring 3 WorkspaceWorker')) {
              childSteps += 1;
              if (childSteps == 1) {
                return LlmChatResponse(
                  content: '',
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'child_exit_1',
                      name: 'sys_exit',
                      arguments: const <String, dynamic>{
                        'exitCode': 0,
                        'summary': 'Child worker completed cleanly.',
                      },
                    ),
                  ],
                  usage: childStepUsage,
                  finishReason: 'tool_calls',
                );
              }
              return LlmChatResponse(
                content: 'Child done.',
                usage: childStepUsage,
                finishReason: 'stop',
              );
            }

            // Card LeadAgent ('implementer')
            parentSteps += 1;
            if (parentSteps == 1) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'sp_worker',
                    name: 'sys_spawn',
                    arguments: const <String, dynamic>{
                      'profile': 'workspace_worker',
                      'name': 'sub-worker',
                      'taskPrompt': 'Quickly exit with summary.',
                      'maxTotalTokens': 4000,
                      'maxCostMicroUsd': 10000,
                    },
                  ),
                ],
                usage: parentStepUsage,
                finishReason: 'tool_calls',
              );
            }
            if (parentSteps == 2) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'wait_worker',
                    name: 'sys_wait',
                    arguments: const <String, dynamic>{'timeoutMs': 15000},
                  ),
                ],
                usage: parentStepUsage,
                finishReason: 'tool_calls',
              );
            }
            return LlmChatResponse(
              content: 'Parent + child settled.',
              usage: parentStepUsage,
              finishReason: 'stop',
            );
          });

          final providerQueue = ProviderExecutionQueue();
          final repoLocks = JjRepositoryLockRegistry();
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: _NoopRetroExecutor(),
          );
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
          );
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLocks,
            actorSessionManager: actorManager,
            jobScheduler: scheduler,
          );
          actorManager.defaultCustomizeConfig = (base) => KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                sessionUuid: base.sessionUuid,
                startupModel: 'local-ollama/deterministic',
                enableStage2Multiprocess: true,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: driver,
                },
                contextWindowSource: _FixedContextWindowSource(),
                repoLockRegistry: repoLocks,
                providerExecutionQueue: providerQueue,
                hooks: base.hooks,
                boardCoordinator: coord,
                stackedTaskManager: coord.stackedTaskManager,
              );

          addTearDown(() async {
            await coord.dispose();
            await actorManager.dispose();
            await scheduler.dispose();
          });

          final createRes = await coord.createCard(
            cardId: 'card_tier1',
            title: 'Card with WorkspaceWorker',
            assigneePersonaId: 'implementer',
            autoStart: true,
            budget: const CardBudget(
              maxTotalTokens: 20000,
              maxUncachedPromptTokens: 10000,
              maxCostMicroUsd: 50000,
            ),
          );
          expect(createRes.ok, isTrue, reason: '${createRes.error}');

          await coord.waitForIdle(timeout: const Duration(seconds: 30));

          // Parent: 3 steps (7500 total, 2400 uncached, 9000 cost)
          // Child:  1 step  (1500 total,  400 uncached, 2000 cost)
          // Exact conservation sum: 9000 total, 2800 uncached, 11000 cost.
          expect(parentSteps, equals(3));
          expect(childSteps, equals(1));
          final loaded = (await coord.store.load('card_tier1')).value!;
          expect(loaded.state, equals(BoardCardState.review));
          expect(loaded.budget.consumedTotalTokens, equals(7500 + 1500));
          expect(loaded.budget.consumedUncachedPromptTokens, equals(2400 + 400));
          expect(loaded.budget.consumedCostMicroUsd, equals(9000 + 2000));

          // Also verify child ceiling enforcement: when remaining card uncached budget is tight,
          // child worker exceeding donated uncached ceiling stops cleanly with EDQUOT and settles.
          var parentSteps2 = 0;
          var childSteps2 = 0;
          final tightDriver = _CallbackLlmDriver((req) {
            final sys = req.prompt.messages.first.content;
            if (sys.contains('Ring 3 WorkspaceWorker')) {
              childSteps2 += 1;
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'child_read_$childSteps2',
                    name: 'sys_jj_status',
                    arguments: const <String, dynamic>{},
                  ),
                ],
                // 1000 uncached exceeds remaining 600!
                usage: const LlmUsageTelemetry(
                  promptTokens: 1200,
                  completionTokens: 200,
                  cachedTokens: 200, // uncached = 1000, total = 1400
                  costMicroUsd: 1000,
                  durationMs: 1,
                ),
                finishReason: 'tool_calls',
              );
            }
            parentSteps2 += 1;
            if (parentSteps2 == 1) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'sp_tight',
                    name: 'sys_spawn',
                    arguments: const <String, dynamic>{
                      'profile': 'workspace_worker',
                      'name': 'tight-worker',
                      'taskPrompt': 'Run status',
                      'maxTotalTokens': 500,
                    },
                  ),
                ],
                usage: const LlmUsageTelemetry(
                  promptTokens: 1000,
                  completionTokens: 100,
                  cachedTokens: 600, // uncached = 400, total = 1100
                  costMicroUsd: 500,
                  durationMs: 1,
                ),
                finishReason: 'tool_calls',
              );
            }
            if (parentSteps2 == 2) {
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'wait_tight',
                    name: 'sys_wait',
                    arguments: const <String, dynamic>{'timeoutMs': 15000},
                  ),
                ],
                usage: const LlmUsageTelemetry(
                  promptTokens: 500,
                  completionTokens: 100,
                  cachedTokens: 500, // uncached = 0
                  costMicroUsd: 100,
                  durationMs: 1,
                ),
                finishReason: 'tool_calls',
              );
            }
            return LlmChatResponse(
              content: 'Wrapped up after child quota stop.',
              usage: LlmUsageTelemetry(
                promptTokens: 200,
                completionTokens: 50,
                cachedTokens: 200,
                costMicroUsd: 50,
                durationMs: 1,
              ),
              finishReason: 'stop',
            );
          });

          actorManager.defaultCustomizeConfig = (base) => KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                sessionUuid: base.sessionUuid,
                startupModel: 'local-ollama/deterministic',
                enableStage2Multiprocess: true,
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: tightDriver,
                },
                contextWindowSource: _FixedContextWindowSource(),
                repoLockRegistry: repoLocks,
                providerExecutionQueue: providerQueue,
                hooks: base.hooks,
                boardCoordinator: coord,
                stackedTaskManager: coord.stackedTaskManager,
              );

          final tightCardRes = await coord.createCard(
            cardId: 'card_tier1_tight',
            title: 'Tight uncached ceiling with child',
            assigneePersonaId: 'implementer',
            autoStart: true,
            budget: const CardBudget(
              maxTotalTokens: 50000,
              maxUncachedPromptTokens: 1000,
            ),
          );
          expect(tightCardRes.ok, isTrue, reason: '${tightCardRes.error}');

          await coord.waitForIdle(timeout: const Duration(seconds: 30));

          // Child stopped right after step 1 (post-usage EDQUOT), settled 1000 uncached into parent ->
          // total card uncached = 400 + 1000 = 1400 >= 1000 -> card safely halted at needs_input (QUOTA_EXCEEDED)!
          expect(childSteps2, equals(1));
          final tightLoaded = (await coord.store.load('card_tier1_tight')).value!;
          expect(tightLoaded.state, equals(BoardCardState.needsInput));
          expect(
            tightLoaded.pendingInput?.escalationReason,
            equals(PendingInputPrompt.reasonQuotaExceeded),
          );
          expect(
            tightLoaded.budget.consumedUncachedPromptTokens,
            greaterThanOrEqualTo(1400),
          );
        },
      );

      test(
        'Check 3 (Consult Mini-Bucket Isolation): hitting default maxSteps (6) or maxTotalTokens (16384) stops ONLY the consultation session without deducting caller quota or crashing caller turn',
        () async {
          const callerUsage = LlmUsageTelemetry(
            promptTokens: 500,
            completionTokens: 100,
            cachedTokens: 200, // uncached = 300, total = 600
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
                  cachedTokens: 100, // uncached = 300, total = 500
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
            // Confirm caller saw structured status: quota_reached in tool result.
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
              contextWindowSource: _FixedContextWindowSource(),
            ),
          );
          addTearDown(bootA.dispose);

          final turnA = await bootA.leadAgent.runTurn(
            userInput: 'Ask architect (step limit test)',
          );
          expect(turnA.ok, isTrue, reason: '${turnA.error}');
          expect(turnA.finalText, contains('Caller survived consult step cap'));
          expect(consultStepsA, equals(defaultConsultMaxStepsPerTurn));
          // Caller quota deducted ZERO from consult session (only caller's own 2 steps).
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
                // 2 steps = 20000 >= 16384 -> triggers TOKEN_QUOTA_EXCEEDED inside consult only!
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
              contextWindowSource: _FixedContextWindowSource(),
            ),
          );
          addTearDown(bootB.dispose);

          final turnB = await bootB.leadAgent.runTurn(
            userInput: 'Ask architect (token limit test)',
          );
          expect(turnB.ok, isTrue, reason: '${turnB.error}');
          expect(turnB.finalText, contains('Caller survived consult token cap'));
          expect(consultStepsB, equals(2));
          // Caller quota still strictly its own 2 steps (ZERO from consult's 20,000 tokens!).
          expect(bootB.pcb.quotaUsage.totalTokensUsed, equals(1200));
          expect(bootB.pcb.quotaUsage.uncachedPromptTokensUsed, equals(600));
          expect(bootB.pcb.quotaUsage.costMicroUsdUsed, equals(1000));
        },
      );

      test(
        'Check 4 (Boundaries, EDQUOT: UNCACHED_TOKEN_QUOTA_EXCEEDED on both tool-call & final-text steps, workspace preservation, and cross-restart persistence)',
        () async {
          final providerQueue = ProviderExecutionQueue();
          final repoLocks = JjRepositoryLockRegistry();
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: _NoopRetroExecutor(),
          );
          final actorManager = ActorSessionManager(
            providerQueue: providerQueue,
            repoLockRegistry: repoLocks,
            jobScheduler: scheduler,
          );
          final coord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
            repoLockRegistry: repoLocks,
            actorSessionManager: actorManager,
            jobScheduler: scheduler,
          );

          addTearDown(() async {
            await coord.dispose();
            await actorManager.dispose();
            await scheduler.dispose();
          });

          // 4-1: Invalid budget limits (<= 0) rejected with EINVAL: INVALID_CARD_BUDGET.
          final zeroBudgetRes = await coord.createCard(
            cardId: 'card_bad_zero',
            title: 'Zero maxTotalTokens',
            budget: const CardBudget(maxTotalTokens: 0),
          );
          expect(zeroBudgetRes.ok, isFalse);
          expect(zeroBudgetRes.error!.code, equals(SyscallErrorCode.einval));
          expect(zeroBudgetRes.error!.reason, equals('INVALID_CARD_BUDGET'));

          final negUncachedRes = await coord.createCard(
            cardId: 'card_bad_neg',
            title: 'Negative maxUncachedPromptTokens',
            budget: const CardBudget(maxUncachedPromptTokens: -10),
          );
          expect(negUncachedRes.ok, isFalse);
          expect(negUncachedRes.error!.code, equals(SyscallErrorCode.einval));
          expect(negUncachedRes.error!.reason, equals('INVALID_CARD_BUDGET'));

          // 4-2: cachedTokens > promptTokens clamps uncachedPromptTokens to 0 (never negative).
          final clampDriver = _CallbackLlmDriver((_) {
            return LlmChatResponse(
              content: 'Clamped response.',
              usage: LlmUsageTelemetry(
                promptTokens: 2000,
                completionTokens: 300,
                cachedTokens: 3000, // > promptTokens! Must clamp to 0.
                costMicroUsd: 500,
                durationMs: 1,
              ),
              finishReason: 'stop',
            );
          });
          actorManager.defaultCustomizeConfig = (base) => KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                sessionUuid: base.sessionUuid,
                startupModel: 'local-ollama/deterministic',
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: clampDriver,
                },
                contextWindowSource: _FixedContextWindowSource(),
                repoLockRegistry: repoLocks,
                providerExecutionQueue: providerQueue,
                hooks: base.hooks,
                boardCoordinator: coord,
                stackedTaskManager: coord.stackedTaskManager,
              );

          final clampCard = await coord.createCard(
            cardId: 'card_clamp',
            title: 'Clamp cachedTokens > promptTokens',
            assigneePersonaId: 'implementer',
            autoStart: true,
          );
          expect(clampCard.ok, isTrue);
          await coord.waitForIdle(timeout: const Duration(seconds: 20));
          final loadedClamp = (await coord.store.load('card_clamp')).value!;
          expect(loadedClamp.state, equals(BoardCardState.review));
          expect(loadedClamp.budget.consumedTotalTokens, equals(2300));
          expect(loadedClamp.budget.consumedUncachedPromptTokens, equals(0));

          // 4-3: EDQUOT UNCACHED_TOKEN_QUOTA_EXCEEDED (maxUncachedPromptTokens: 1500)
          //   Subcase A: Step 2 returns tool calls (cumulative uncached 1600 >= 1500)
          //   Subcase B: Step 2 returns final text only (`canonicalCalls.isEmpty`, RV-001 post-run check)
          const step800Uncached = LlmUsageTelemetry(
            promptTokens: 2000,
            completionTokens: 500,
            cachedTokens: 1200, // uncached = 800, total = 2500
            costMicroUsd: 3000,
            durationMs: 1,
          );

          final stepsByCard = <String, int>{};
          final edquotDriver = _CallbackLlmDriver((req) {
            final firstUser = req.prompt.messages
                .firstWhere((m) => m.role == ProjectedRole.user)
                .content;
            final isTextOnlyFinal = firstUser.contains('card_edquot_text');
            final cid = isTextOnlyFinal ? 'card_edquot_text' : 'card_edquot_tool';
            final step = (stepsByCard[cid] ?? 0) + 1;
            stepsByCard[cid] = step;

            if (step == 1) {
              // Step 1 writes a workspace file that MUST survive EDQUOT intact!
              return LlmChatResponse(
                content: '',
                toolCalls: <LlmToolCallSpec>[
                  LlmToolCallSpec(
                    id: 'w_${cid}_1',
                    name: 'sys_write_file',
                    arguments: <String, dynamic>{
                      'path': '/workspace/preserved_$cid.txt',
                      'content': 'preserved work for $cid\n',
                    },
                  ),
                ],
                usage: step800Uncached,
                finishReason: 'tool_calls',
              );
            }

            if (isTextOnlyFinal) {
              // Step 2: final text only (`canonicalCalls.isEmpty`), cumulative uncached = 1600 >= 1500!
              return LlmChatResponse(
                content: 'Trying to finish with final text.',
                usage: step800Uncached,
                finishReason: 'stop',
              );
            }

            // Step 2 (tool-call case): cumulative uncached = 1600 >= 1500 -> blocked before tool exec!
            return LlmChatResponse(
              content: '',
              toolCalls: <LlmToolCallSpec>[
                LlmToolCallSpec(
                  id: 'w_${cid}_2',
                  name: 'sys_write_file',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/should_not_exist.txt',
                    'content': 'should not be written\n',
                  },
                ),
              ],
              usage: step800Uncached,
              finishReason: 'tool_calls',
            );
          });

          actorManager.defaultCustomizeConfig = (base) => KernelBootstrapConfig(
                workspaceHostRoot: base.workspaceHostRoot,
                agentHomeDir: base.agentHomeDir,
                personaId: base.personaId,
                executionRoots: base.executionRoots,
                sessionId: base.sessionId,
                sessionUuid: base.sessionUuid,
                startupModel: 'local-ollama/deterministic',
                llmDrivers: <LlmProviderId, LlmDriver>{
                  LlmProviderId.localOllama: edquotDriver,
                },
                contextWindowSource: _FixedContextWindowSource(),
                repoLockRegistry: repoLocks,
                providerExecutionQueue: providerQueue,
                hooks: base.hooks,
                boardCoordinator: coord,
                stackedTaskManager: coord.stackedTaskManager,
              );

          for (final cid in const <String>[
            'card_edquot_tool',
            'card_edquot_text',
          ]) {
            final res = await coord.createCard(
              cardId: cid,
              title: 'EDQUOT $cid',
              assigneePersonaId: 'implementer',
              autoStart: true,
              budget: const CardBudget(
                maxTotalTokens: 100000,
                maxUncachedPromptTokens: 1500,
              ),
            );
            expect(res.ok, isTrue, reason: '${res.error}');
          }

          await coord.waitForIdle(timeout: const Duration(seconds: 30));

          for (final cid in const <String>[
            'card_edquot_tool',
            'card_edquot_text',
          ]) {
            final card = coord.getCard(cid)!;
            expect(
              card.state,
              equals(BoardCardState.needsInput),
              reason: '$cid must NOT slip into review when uncached budget exceeded',
            );
            expect(
              card.pendingInput?.escalationReason,
              equals(PendingInputPrompt.reasonQuotaExceeded),
            );
            expect(
              card.pendingInput?.question,
              contains('UNCACHED_TOKEN_QUOTA_EXCEEDED'),
            );
            expect(card.budget.consumedUncachedPromptTokens, equals(1600));
            expect(card.budget.consumedTotalTokens, equals(5000));
            expect(card.budget.consumedCostMicroUsd, equals(6000));

            // Step 1 workspace file is preserved intact!
            final preservedFile = File(
              p.join(card.workspaceRoot, 'preserved_$cid.txt'),
            );
            expect(preservedFile.existsSync(), isTrue);
            expect(
              preservedFile.readAsStringSync(),
              equals('preserved work for $cid\n'),
            );
            if (cid == 'card_edquot_tool') {
              expect(
                File(p.join(card.workspaceRoot, 'should_not_exist.txt'))
                    .existsSync(),
                isFalse,
              );
            }
          }

          // Simulate full daemon restart: dispose & reconstruct fresh BoardCoordinator + SessionSnapshotStore.
          await actorManager.dispose();
          await coord.dispose();

          final restartedCoord = BoardCoordinator(
            agentHomeDir: botHome,
            defaultTargetWorkspaceDir: botHome,
          );
          addTearDown(restartedCoord.dispose);
          await restartedCoord.restoreAndReconcile();

          final snapshotStore = SessionSnapshotStore(stateRootDir: botHome);
          for (final cid in const <String>[
            'card_edquot_tool',
            'card_edquot_text',
          ]) {
            final restoredCard = restartedCoord.getCard(cid)!;
            expect(restoredCard.state, equals(BoardCardState.needsInput));
            expect(
              restoredCard.budget.consumedUncachedPromptTokens,
              equals(1600),
            );

            final snapRes = await snapshotStore.loadBySessionKey(
              SessionKey(personaId: 'implementer', contextId: 'card:$cid'),
            );
            expect(snapRes.ok, isTrue, reason: '${snapRes.error}');
            expect(
              snapRes.value!.header.quotaUsage.uncachedPromptTokensUsed,
              equals(1600),
            );
            expect(
              snapRes.value!.header.quotaUsage.uncachedPromptTokensUsed,
              equals(restoredCard.budget.consumedUncachedPromptTokens),
            );
          }
        },
      );
    },
  );
}
