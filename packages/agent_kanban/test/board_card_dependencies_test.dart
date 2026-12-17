import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart' hide BoardActorType, BoardCardState, BoardIntegrationStatus;
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BatchCreateCardItem, BoardActorType, BoardCardState, BoardCoordinator, BoardIntegrationStatus, StackedTaskManager;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('WP-2 [D-1811]/[D-1812]/[D-1813] Card Dependencies, Auto-Promotion & Unstarted Catch-up', () {
    test(
      'rejects missing dependencies, self-dependencies, 2/3-node cycles, and unmet dependency transitions with ZERO side effects across create/batchCreate/update',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Deps\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final wsDir = Directory(p.join(repo.path, '.agent_os', 'ws'));

        // 1. Missing dependency on createCard -> EINVAL: DEPENDENCY_CARD_NOT_FOUND, 0 WS created.
        final missingCreate = await coordinator.createCard(
          cardId: 'card_missing_dep',
          title: 'Missing dep',
          dependsOnCardIds: const <String>['does_not_exist'],
        );
        expect(missingCreate.ok, isFalse);
        expect(missingCreate.error!.code, SyscallErrorCode.einval);
        expect(missingCreate.error!.reason, 'DEPENDENCY_CARD_NOT_FOUND');
        expect(coordinator.getCard('card_missing_dep'), isNull);
        expect(wsDir.existsSync() ? wsDir.listSync() : const <FileSystemEntity>[], isEmpty);

        // 2. Self-dependency on createCard -> EINVAL: DEPENDENCY_CYCLE_DETECTED, 0 WS created.
        final selfCreate = await coordinator.createCard(
          cardId: 'card_self_dep',
          title: 'Self dep',
          dependsOnCardIds: const <String>['card_self_dep'],
        );
        expect(selfCreate.ok, isFalse);
        expect(selfCreate.error!.code, SyscallErrorCode.einval);
        expect(selfCreate.error!.reason, 'DEPENDENCY_CYCLE_DETECTED');
        expect(coordinator.getCard('card_self_dep'), isNull);

        // 3. Create valid chain A <- B <- C, then attempt 3-node cycle A -> C via updateCard.
        final cardA = (await coordinator.createCard(
          cardId: 'card_a',
          title: 'Card A',
          initialState: BoardCardState.backlog,
        ))
            .value!;
        final cardB = (await coordinator.createCard(
          cardId: 'card_b',
          title: 'Card B',
          dependsOnCardIds: <String>[cardA.cardId],
          initialState: BoardCardState.backlog,
        ))
            .value!;
        final cardC = (await coordinator.createCard(
          cardId: 'card_c',
          title: 'Card C',
          dependsOnCardIds: <String>[cardB.cardId],
          initialState: BoardCardState.backlog,
        ))
            .value!;

        final cycleUpd = await coordinator.updateCard(
          cardId: cardA.cardId,
          dependsOnCardIds: <String>[cardC.cardId],
        );
        expect(cycleUpd.ok, isFalse);
        expect(cycleUpd.error!.code, SyscallErrorCode.einval);
        expect(cycleUpd.error!.reason, 'DEPENDENCY_CYCLE_DETECTED');
        expect(
          cycleUpd.error!.details?['cyclePath'],
          isA<List<String>>().having((l) => l.length, 'length', greaterThanOrEqualTo(4)),
        );
        expect(coordinator.getCard(cardA.cardId)!.dependsOnCardIds, isEmpty);

        // 4. batchCreateCards cycle via tempId -> EINVAL: DEPENDENCY_CYCLE_DETECTED, 0 cards created.
        final batchCycle = await coordinator.batchCreateCards(
          items: const <BatchCreateCardItem>[
            BatchCreateCardItem(
              tempId: 't1',
              title: 'T1',
              dependsOnCardIds: <String>['t2'],
            ),
            BatchCreateCardItem(
              tempId: 't2',
              title: 'T2',
              dependsOnCardIds: <String>['t1'],
            ),
          ],
        );
        expect(batchCycle.ok, isFalse);
        expect(batchCycle.error!.code, SyscallErrorCode.einval);
        expect(batchCycle.error!.reason, 'DEPENDENCY_CYCLE_DETECTED');
        expect(coordinator.cards.length, 3);

        // 5. batchCreateCards explicit ready with unmet tempId dependency -> ECONFLICT: UNMET_CARD_DEPENDENCIES, 0 cards created.
        final batchUnmet = await coordinator.batchCreateCards(
          items: const <BatchCreateCardItem>[
            BatchCreateCardItem(
              tempId: 't_first',
              title: 'First',
            ),
            BatchCreateCardItem(
              tempId: 't_second',
              title: 'Second',
              dependsOnTempIds: <String>['t_first'],
              initialState: BoardCardState.ready,
            ),
          ],
        );
        expect(batchUnmet.ok, isFalse);
        expect(batchUnmet.error!.code, SyscallErrorCode.econflict);
        expect(batchUnmet.error!.reason, 'UNMET_CARD_DEPENDENCIES');
        expect(coordinator.cards.length, 3);

        // 6. createCard(autoStart: true) with unmet dependency -> ECONFLICT: UNMET_CARD_DEPENDENCIES, 0 WS created.
        final createBlocked = await coordinator.createCard(
          cardId: 'card_blocked_start',
          title: 'Blocked start',
          dependsOnCardIds: <String>[cardA.cardId],
          autoStart: true,
        );
        expect(createBlocked.ok, isFalse);
        expect(createBlocked.error!.code, SyscallErrorCode.econflict);
        expect(createBlocked.error!.reason, 'UNMET_CARD_DEPENDENCIES');
        expect(coordinator.getCard('card_blocked_start'), isNull);

        // 7. transitionCard(ready / in_progress) while cardA is in_progress or done-but-not-integrated -> rejected!
        final transReadyBlocked = await coordinator.transitionCard(
          cardId: cardB.cardId,
          toState: BoardCardState.ready,
        );
        expect(transReadyBlocked.ok, isFalse);
        expect(transReadyBlocked.error!.code, SyscallErrorCode.econflict);
        expect(transReadyBlocked.error!.reason, 'UNMET_CARD_DEPENDENCIES');
        expect(
          transReadyBlocked.error!.details?['unmetDependencyCardIds'],
          equals(<String>[cardA.cardId]),
        );

        // Even when cardA reaches `done` with `autoIntegrateOnDone` disabled / `integrationStatus == notIntegrated`,
        // `isDependencySatisfiedLocked` must remain false while `autoIntegrateOnDone == true`!
        await coordinator.ledger.transitionCard(
          cardId: cardA.cardId,
          toState: BoardCardState.inProgress,
        );
        await coordinator.ledger.transitionCard(
          cardId: cardA.cardId,
          toState: BoardCardState.review,
        );
        await coordinator.ledger.transitionCard(
          cardId: cardA.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        expect(
          coordinator.getCard(cardA.cardId)!.integrationStatus,
          BoardIntegrationStatus.notIntegrated,
        );
        final stillUnintegrated = await coordinator.transitionCard(
          cardId: cardB.cardId,
          toState: BoardCardState.inProgress,
        );
        expect(stillUnintegrated.ok, isFalse);
        expect(stillUnintegrated.error!.reason, 'UNMET_CARD_DEPENDENCIES');
      },
    );

    test(
      'batchCreateCards resolves tempId dependencies in topological order, auto-promotes backlog -> ready on mainline integration, and rebases unstarted root card onto latest mainline before first LLM turn',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# E2E Chain\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        var sawUpstreamFileAtTurnZero = false;
        late BoardCoordinator coordinator;

        final llm = ScriptedFakeLlmDriver(
          onChat: (req, _) {
            final msgTexts =
                req.prompt.messages.map((m) => m.content).toList();
            final sysText = msgTexts.join('\n');
            final hasToolResult =
                req.prompt.messages.any((m) => m.role == ProjectedRole.tool);
            final isReview = sysText.contains('# Independent Review Request:');

            final allCards = coordinator.cards;
            final step2Card = allCards
                .where((c) => c.title == 'Step 2 dependent')
                .firstOrNull;
            final idMatch = RegExp(
              r'# (?:Assigned Board Card|Independent Review Request):\s*([^\s\r\n]+)',
            ).firstMatch(sysText);
            final activeCardId = idMatch?.group(1) ?? '';
            final isStep2 = step2Card != null && activeCardId == step2Card.cardId;

            if (isReview) {
              if (!hasToolResult) {
                return <LlmStreamEvent>[
                  makeLlmDoneEvent(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_rev_$activeCardId',
                        name: 'sys_board_transition',
                        arguments: <String, dynamic>{
                          'cardId': activeCardId,
                          'toState': 'done',
                          'comment': 'Verified.',
                        },
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'Approved $activeCardId'),
              ];
            }

            // Implementation turn: check if we are on the dependent card (`step2`).
            if (isStep2) {
              final wp2WsFile = File(
                p.join(
                  step2Card.workspaceRoot,
                  'from_step1.txt',
                ),
              );
              sawUpstreamFileAtTurnZero = wp2WsFile.existsSync() &&
                  wp2WsFile.readAsStringSync() == 'step1 output\n';

              if (!hasToolResult) {
                return <LlmStreamEvent>[
                  makeLlmDoneEvent(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'tc_write_2',
                        name: 'sys_write_file',
                        arguments: <String, dynamic>{
                          'path': '/workspace/from_step2.txt',
                          'content': 'step2 output\n',
                        },
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'Implemented step 2'),
              ];
            }

            // Implementation turn for step 1 (`card_01`).
            if (!hasToolResult) {
              return <LlmStreamEvent>[
                makeLlmDoneEvent(
                  toolCalls: <LlmToolCallSpec>[
                    LlmToolCallSpec(
                      id: 'tc_write_1',
                      name: 'sys_write_file',
                      arguments: <String, dynamic>{
                        'path': '/workspace/from_step1.txt',
                        'content': 'step1 output\n',
                      },
                    ),
                  ],
                ),
              ];
            }
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'Implemented step 1'),
            ];
          },
        );

        final repoLocks = JjRepositoryLockRegistry();
        final providerQueue = ProviderExecutionQueue();
        final jobScheduler = BackgroundJobScheduler(
          providerQueue: providerQueue,
          repoLockRegistry: repoLocks,
        );
        final actorManager = ActorSessionManager(
          providerQueue: providerQueue,
          repoLockRegistry: repoLocks,
          jobScheduler: jobScheduler,
          defaultCustomizeConfig: (base) =>
              KanbanSystemService.applyContributionToConfig(
            KernelBootstrapConfig(
              workspaceHostRoot: base.workspaceHostRoot,
              agentHomeDir: base.agentHomeDir,
              personaId: base.personaId,
              executionRoots: base.executionRoots,
              sessionId: base.sessionId,
              sessionUuid: base.sessionUuid,
              repoLockRegistry: base.repoLockRegistry,
              providerExecutionQueue: base.providerExecutionQueue,
              clock: base.clock,
              hooks: base.hooks,
              jjWorkspaceName: base.jjWorkspaceName,
              jjWorkspaceRoot: base.jjWorkspaceRoot,
              initialJjTxContext: base.initialJjTxContext,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: llm,
              },
            ),
            boardCoordinatorProvider: () => coordinator,
            stackedTaskManagerProvider: () => coordinator.stackedTaskManager,
          ),
        );
        coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          repoLockRegistry: repoLocks,
          actorSessionManager: actorManager,
          jobScheduler: jobScheduler,
          autoIntegrateOnDone: true,
          autoArchiveOnIntegrated: true,
          resolvePubOffline: false,
        );
        addTearDown(() async {
          await coordinator.dispose();
          await actorManager.dispose();
          await jobScheduler.dispose();
        });

        // Submit step 2 BEFORE step 1 in the batch array to verify topological creation & autoStartFirst!
        final batchRes = await coordinator.batchCreateCards(
          autoStartFirst: true,
          items: const <BatchCreateCardItem>[
            BatchCreateCardItem(
              tempId: 'step2',
              title: 'Step 2 dependent',
              assigneePersonaId: 'implementer',
              reviewerPersonaId: 'reviewer',
              dependsOnTempIds: <String>['step1'],
            ),
            BatchCreateCardItem(
              tempId: 'step1',
              title: 'Step 1 upstream',
              assigneePersonaId: 'implementer',
              reviewerPersonaId: 'reviewer',
            ),
          ],
        );
        expect(batchRes.ok, isTrue, reason: '${batchRes.error}');
        final createdStep2 = batchRes.value![0];
        final createdStep1 = batchRes.value![1];
        expect(createdStep2.dependsOnCardIds, equals(<String>[createdStep1.cardId]));

        // Single waitForIdle() must drain Step 1 implement -> review -> done -> integrate ->
        // promote Step 2 -> rebase Step 2 WS -> Step 2 implement -> review -> done -> integrate!
        await coordinator.waitForIdle(timeout: const Duration(seconds: 40));

        final finalStep1 = coordinator.getCard(createdStep1.cardId)!;
        final finalStep2 = coordinator.getCard(createdStep2.cardId)!;

        expect(
          finalStep1.state,
          BoardCardState.done,
          reason:
              'step1 diag=${finalStep1.diagnosticReason} log=${finalStep1.discussionLog.map((e) => '${e.eventKind}:${e.message}')} step2 state=${finalStep2.state} diag=${finalStep2.diagnosticReason}',
        );
        expect(finalStep1.integrationStatus, BoardIntegrationStatus.integrated);
        expect(finalStep2.state, BoardCardState.done);
        expect(finalStep2.integrationStatus, BoardIntegrationStatus.integrated);

        // Step 2 must have seen Step 1's mainline-merged file at turn 0 via catchUpUnstartedRootCardToMainline!
        expect(sawUpstreamFileAtTurnZero, isTrue);

        // Both files landed in mainline repo.
        expect(
          File(p.join(repo.path, 'from_step1.txt')).readAsStringSync(),
          equals('step1 output\n'),
        );
        expect(
          File(p.join(repo.path, 'from_step2.txt')).readAsStringSync(),
          equals('step2 output\n'),
        );

        // Both cards were auto-archived after integration.
        expect(finalStep1.workspaceArchived, isTrue);
        expect(finalStep2.workspaceArchived, isTrue);
      },
      timeout: const Timeout(Duration(seconds: 60)),
    );

    test(
      'Kind: acceptance dependency remains unmet until Finalizer commits, then auto-promotes downstream card',
      () async {
        final repo = initTempJjRepo(
          initialFiles: <String, String>{
            'README.md': '# Acc Dep\n',
            'docs/plan_index.md':
                '| plan | tier | summary | state | completed | notes |\n'
                    '| --- | --- | --- | --- | --- | --- |\n'
                    '| `plan_20261216_accdep` | Light | Acc dep | accepting | — | init |\n',
            'docs/plan_20261216_accdep/90_status.md': 'tier: Light\n'
                'state: accepting\n'
                'worklog: disabled\n\n'
                '## 本流統合状態\n'
                '- **統合状態**: `待ち`\n\n'
                '## REQの実装・受け入れ\n'
                '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                '| REQ-01 | Done | D-01 | 今回実装 | test | E1 | WP-1 | implemented | ok | pass |\n',
          },
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );
        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final accCard = (await coordinator.createCard(
          cardId: 'card_acc_dep',
          title: 'Acceptance',
          acceptanceCriteria:
              'Plan: docs/plan_20261216_accdep | Kind: acceptance',
          initialState: BoardCardState.review,
        ))
            .value!;
        final followUp = (await coordinator.createCard(
          cardId: 'card_followup',
          title: 'Follow up',
          dependsOnCardIds: <String>[accCard.cardId],
          initialState: BoardCardState.backlog,
        ))
            .value!;

        // Transition accCard -> done; integrator runs Finalizer and promotes followUp!
        await coordinator.transitionCard(
          cardId: accCard.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final doneAcc = coordinator.getCard(accCard.cardId)!;
        expect(
          doneAcc.finalizerCommitId,
          isNotNull,
          reason:
              'state=${doneAcc.state} int=${doneAcc.integrationStatus} diag=${doneAcc.diagnosticReason} prompt=${doneAcc.pendingInput?.question} ctx=${doneAcc.pendingInput?.contextSummary}',
        );
        expect(
          coordinator.getCard(followUp.cardId)!.state,
          BoardCardState.ready,
        );
        expect(
          jsonEncode(doneAcc.toJson()),
          contains(doneAcc.finalizerCommitId!),
        );
      },
    );
  });
}
