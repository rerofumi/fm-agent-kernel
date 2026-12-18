import 'dart:async';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('WP-1A board_dispatch & ready recovery [D-2101][D-2102][D-2106][D-2108]', () {
    test(
      'dispatchCard validates state/assignee/deps, is idempotent while active, and never double-enqueues',
      () async {
        final botHome = initTempBotHome(personas: const <String>['implementer']).path;
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# dispatch\n'},
          initialCommit: true,
        );
        final repoLock = JjRepositoryLockRegistry();
        final providerQueue = ProviderExecutionQueue();
        final jobScheduler = BackgroundJobScheduler(
          repoLockRegistry: repoLock,
          providerQueue: providerQueue,
        );
        final gate = Completer<void>();
        final llm = ScriptedFakeLlmDriver(
          onChat: (request, cancelToken) async {
            await gate.future;
            return <LlmStreamEvent>[
              makeLlmDoneEvent(content: 'dispatch test complete'),
            ];
          },
        );
        final actorManager = ActorSessionManager(
          providerQueue: providerQueue,
          repoLockRegistry: repoLock,
          jobScheduler: jobScheduler,
          defaultCustomizeConfig: (base) => base.copyWith(
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: llm,
            },
            contextWindowSource: const FixedContextWindowSource(),
          ),
        );
        final coordinator = BoardCoordinator(
          agentHomeDir: botHome,
          defaultTargetWorkspaceDir: repo.path,
          repoLockRegistry: repoLock,
          actorSessionManager: actorManager,
          jobScheduler: jobScheduler,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(() async {
          if (!gate.isCompleted) {
            gate.complete();
          }
          await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
          await coordinator.dispose();
          await actorManager.dispose();
          await jobScheduler.dispose();
        });

        // Missing card -> CARD_NOT_FOUND.
        final missing = await coordinator.dispatchCard(cardId: 'nope');
        expect(missing.ok, isFalse);
        expect(missing.error!.reason, 'CARD_NOT_FOUND');

        // Backlog card -> CARD_NOT_READY with zero side effects.
        final backlog = await coordinator.createCard(
          cardId: 'card_backlog',
          title: 'Backlog',
          assigneePersonaId: 'implementer',
        );
        expect(backlog.ok, isTrue, reason: '${backlog.error}');
        final notReady = await coordinator.dispatchCard(cardId: 'card_backlog');
        expect(notReady.ok, isFalse);
        expect(notReady.error!.reason, 'CARD_NOT_READY');
        expect(coordinator.getCard('card_backlog')!.state, BoardCardState.backlog);

        // ready card dispatches once, then is an idempotent no-op while active.
        final readyRes = await coordinator.createCard(
          cardId: 'card_ready',
          title: 'Ready',
          assigneePersonaId: 'implementer',
          initialState: BoardCardState.ready,
        );
        expect(readyRes.ok, isTrue, reason: '${readyRes.error}');
        final first = await coordinator.dispatchCard(
          cardId: 'card_ready',
          originChatContextId: 'chat:direct:implementer',
          originPersonaId: 'implementer',
        );
        expect(first.ok, isTrue, reason: '${first.error}');
        expect(first.value!.dispatched, isTrue);
        expect(first.value!.alreadyActive, isFalse);
        final second = await coordinator.dispatchCard(cardId: 'card_ready');
        expect(second.ok, isTrue, reason: '${second.error}');
        expect(second.value!.dispatched, isFalse);
        expect(second.value!.alreadyActive, isTrue);

        // Creation guard: Bot autoStart without assignee is rejected with zero side effects.
        final noAssignee = await coordinator.createCard(
          cardId: 'card_no_assignee',
          title: 'No assignee',
          autoStart: true,
        );
        expect(noAssignee.ok, isFalse);
        expect(noAssignee.error!.code, SyscallErrorCode.einval);
        expect(noAssignee.error!.reason, 'MISSING_ASSIGNEE_PERSONA');
        expect(coordinator.getCard('card_no_assignee'), isNull);

        // Existing unmet dependency priority is preserved over assignee guard.
        final blocked = await coordinator.createCard(
          cardId: 'card_blocked_dep',
          title: 'Blocked dep',
          dependsOnCardIds: <String>['card_backlog'],
          autoStart: true,
        );
        expect(blocked.ok, isFalse);
        expect(blocked.error!.code, SyscallErrorCode.econflict);
        expect(blocked.error!.reason, 'UNMET_CARD_DEPENDENCIES');

        // Restart recovery: a persisted ready card with assignee is re-enqueued.
        final persistReady = await coordinator.createCard(
          cardId: 'card_recover',
          title: 'Recover me',
          assigneePersonaId: 'implementer',
          initialState: BoardCardState.ready,
        );
        expect(persistReady.ok, isTrue, reason: '${persistReady.error}');
        await coordinator.dispose();
        final restarted = BoardCoordinator(
          agentHomeDir: botHome,
          defaultTargetWorkspaceDir: repo.path,
          repoLockRegistry: repoLock,
          actorSessionManager: actorManager,
          jobScheduler: jobScheduler,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(() async {
          if (!gate.isCompleted) gate.complete();
          await restarted.waitForIdle(timeout: const Duration(seconds: 20));
          await restarted.dispose();
        });
        await restarted.restoreAndReconcile();
        expect(
          restarted.eventBus.isCardActive('card_recover') ||
              restarted.eventBus.isCardQueued('card_recover') ||
              restarted.getCard('card_recover')!.state != BoardCardState.ready,
          isTrue,
          reason: 'ready card should be re-enqueued on restore',
        );
      },
    );
  });
}
