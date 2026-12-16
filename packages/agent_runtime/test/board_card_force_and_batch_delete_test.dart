import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('BoardCard Force Delete & Batch Delete', () {
    test(
      'force delete detaches direct children and clears dependency references on surviving cards',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# ForceDelete\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final parent = (await coordinator.createCard(
          cardId: 'card_parent',
          title: 'Parent Task',
          initialState: BoardCardState.backlog,
        ))
            .value!;
        final child = (await coordinator.createCard(
          cardId: 'card_child',
          title: 'Child Task',
          parentTaskId: parent.cardId,
          initialState: BoardCardState.backlog,
        ))
            .value!;
        final dependent = (await coordinator.createCard(
          cardId: 'card_dependent',
          title: 'Dependent Task',
          dependsOnCardIds: <String>[parent.cardId],
          initialState: BoardCardState.backlog,
        ))
            .value!;

        // Normal delete rejects parent because it has a child and a dependent.
        final normalDel = await coordinator.deleteCardWithCascade(parent.cardId);
        expect(normalDel.ok, isFalse);
        expect(normalDel.error!.code, SyscallErrorCode.econflict);
        expect(normalDel.error!.reason, 'TASK_HAS_DESCENDANTS');

        // Force delete succeeds, detaching child and clearing dependency on dependent.
        final forceDel = await coordinator.deleteCardWithCascade(
          parent.cardId,
          abandonChange: true,
          force: true,
        );
        expect(forceDel.ok, isTrue, reason: forceDel.error?.message);
        expect(forceDel.value!.deleted, isTrue);
        expect(forceDel.value!.detachedChildCardIds, contains(child.cardId));
        expect(
          forceDel.value!.clearedDependencyCardIds,
          contains(dependent.cardId),
        );

        expect(coordinator.getCard(parent.cardId), isNull);
        final updatedChild = coordinator.getCard(child.cardId);
        expect(updatedChild, isNotNull);
        expect(updatedChild!.parentTaskId, isNull);

        final updatedDep = coordinator.getCard(dependent.cardId);
        expect(updatedDep, isNotNull);
        expect(updatedDep!.dependsOnCardIds, isEmpty);
      },
    );

    test(
      'batchDeleteCards by states=[done] deletes done hierarchy bottom-up while keeping non-done cards',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# BatchDone\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final doneParent = (await coordinator.createCard(
          cardId: 'done_parent',
          title: 'Done Parent',
          initialState: BoardCardState.done,
        ))
            .value!;
        final doneChild = (await coordinator.createCard(
          cardId: 'done_child',
          title: 'Done Child',
          parentTaskId: doneParent.cardId,
          dependsOnCardIds: <String>[doneParent.cardId],
          initialState: BoardCardState.done,
        ))
            .value!;
        final activeCard = (await coordinator.createCard(
          cardId: 'active_backlog',
          title: 'Active Backlog',
          initialState: BoardCardState.backlog,
        ))
            .value!;

        final batchRes = await coordinator.batchDeleteCards(
          states: const <BoardCardState>[BoardCardState.done],
          force: false,
        );
        expect(batchRes.ok, isTrue, reason: batchRes.error?.message);
        final value = batchRes.value!;
        expect(value.failedCards, isEmpty);
        expect(
          value.deletedCardIds,
          equals(<String>[doneChild.cardId, doneParent.cardId]),
        );
        expect(coordinator.getCard(doneParent.cardId), isNull);
        expect(coordinator.getCard(doneChild.cardId), isNull);
        expect(coordinator.getCard(activeCard.cardId), isNotNull);
      },
    );

    test(
      'batchDeleteCards reports partial failures when force=false and succeeds when force=true',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# PartialBatch\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final failedStandalone = (await coordinator.createCard(
          cardId: 'failed_standalone',
          title: 'Failed Standalone',
          initialState: BoardCardState.failed,
        ))
            .value!;
        final prereq = (await coordinator.createCard(
          cardId: 'prereq_unneeded',
          title: 'Unneeded Prereq',
          initialState: BoardCardState.backlog,
        ))
            .value!;
        final survivor = (await coordinator.createCard(
          cardId: 'survivor_card',
          title: 'Survivor Card',
          dependsOnCardIds: <String>[prereq.cardId],
          initialState: BoardCardState.backlog,
        ))
            .value!;

        final softBatch = await coordinator.batchDeleteCards(
          cardIds: <String>[failedStandalone.cardId, prereq.cardId],
          abandonChange: true,
          force: false,
        );
        expect(softBatch.ok, isTrue);
        expect(softBatch.value!.deletedCardIds, equals(<String>[failedStandalone.cardId]));
        expect(softBatch.value!.failedCards.length, equals(1));
        expect(softBatch.value!.failedCards.first.cardId, equals(prereq.cardId));
        expect(
          softBatch.value!.failedCards.first.reason,
          equals('REFERENCED_BY_DEPENDENT_CARDS'),
        );

        final forceBatch = await coordinator.batchDeleteCards(
          cardIds: <String>[prereq.cardId],
          abandonChange: true,
          force: true,
        );
        expect(forceBatch.ok, isTrue);
        expect(forceBatch.value!.failedCards, isEmpty);
        expect(forceBatch.value!.deletedCardIds, equals(<String>[prereq.cardId]));
        expect(
          forceBatch.value!.clearedDependencyCardIds,
          contains(survivor.cardId),
        );
        expect(coordinator.getCard(prereq.cardId), isNull);
        expect(coordinator.getCard(survivor.cardId)!.dependsOnCardIds, isEmpty);
      },
    );
  });
}
