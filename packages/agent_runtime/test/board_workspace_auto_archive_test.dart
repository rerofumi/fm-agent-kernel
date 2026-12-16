import 'dart:io';

import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('WP-2 [D-1816] Workspace Auto-Archive, Guard Separation & Restart Convergence', () {
    test(
      '6-condition AND gate auto-archives completed leaf preserving mainline history (abandonChange=false), blocks while active, and cascades bottom-up when child finishes after parent',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Archive\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          autoArchiveOnIntegrated: true,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final events = <BoardEvent>[];
        final sub = coordinator.events.listen(events.add);
        addTearDown(sub.cancel);

        // Parent + stacked child: parent finishes BEFORE child -> waits for child, then child triggers bottom-up archive!
        final parent = (await coordinator.createCard(
          cardId: 'card_par_arch',
          title: 'Parent card',
          initialState: BoardCardState.review,
        ))
            .value!;
        final child = (await coordinator.createCard(
          cardId: 'card_ch_arch',
          title: 'Child card',
          parentTaskId: parent.cardId,
          initialState: BoardCardState.inProgress,
        ))
            .value!;

        File(p.join(parent.workspaceRoot, 'parent.txt'))
            .writeAsStringSync('parent work\n');
        await coordinator.syncCardAndCascade(parent.cardId);

        File(p.join(child.workspaceRoot, 'child.txt'))
            .writeAsStringSync('child work\n');
        await coordinator.syncCardAndCascade(child.cardId);

        // Transition parent -> done FIRST while child is still in_progress.
        await coordinator.transitionCard(
          cardId: parent.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final waitingParent = coordinator.getCard(parent.cardId)!;
        expect(waitingParent.state, BoardCardState.done);
        expect(waitingParent.integrationStatus, BoardIntegrationStatus.integrated);
        // Must NOT archive parent while child workspace is still unarchived!
        expect(waitingParent.workspaceArchived, isFalse);
        expect(Directory(waitingParent.workspaceRoot).existsSync(), isTrue);

        // Now complete child (in_progress -> review -> done).
        await coordinator.transitionCard(
          cardId: child.cardId,
          toState: BoardCardState.review,
          actorType: BoardActorType.human,
        );
        await coordinator.transitionCard(
          cardId: child.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final archivedChild = coordinator.getCard(child.cardId)!;
        final archivedParent = coordinator.getCard(parent.cardId)!;
        expect(archivedChild.workspaceArchived, isTrue);
        expect(archivedParent.workspaceArchived, isTrue);
        expect(Directory(archivedChild.workspaceRoot).existsSync(), isFalse);
        expect(Directory(archivedParent.workspaceRoot).existsSync(), isFalse);

        // Mainline history MUST still contain both changes (abandonChange=false).
        final wsListOut =
            mustRunJjSync(repo.path, const <String>['workspace', 'list']).stdout
                as String;
        expect(wsListOut, isNot(contains(archivedChild.workspaceName)));
        expect(wsListOut, isNot(contains(archivedParent.workspaceName)));

        final logPar = (mustRunJjSync(
          repo.path,
          <String>['log', '--no-graph', '-r', '::@- & change_id(${archivedParent.workingChangeId})', '-T', 'change_id'],
        ).stdout as String).trim();
        final logCh = (mustRunJjSync(
          repo.path,
          <String>['log', '--no-graph', '-r', '::@- & change_id(${archivedChild.workingChangeId})', '-T', 'change_id'],
        ).stdout as String).trim();
        expect(logPar, isNotEmpty);
        expect(logCh, isNotEmpty);

        final archivedEventIds = events
            .where((e) => e.kind == BoardEventKind.cardWorkspaceArchived)
            .map((e) => e.cardId)
            .toList(growable: false);
        expect(
          archivedEventIds,
          containsAllInOrder(<String>[child.cardId, parent.cardId]),
        );
      },
    );

    test(
      'separates deleteCard (TASK_HAS_DESCENDANTS / REFERENCED_BY_DEPENDENT_CARDS) from archiveCard (HAS_UNARCHIVED_DESCENDANT_WORKSPACES / CANNOT_ABANDON_INTEGRATED_CHANGE) and respects active probe',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Guards\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        var activeProbeCardId = '';
        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          autoArchiveOnIntegrated: false,
          resolvePubOffline: false,
        );
        coordinator.ledger.isCardActiveProbe = (id) => id == activeProbeCardId;
        addTearDown(coordinator.dispose);

        final parent = (await coordinator.createCard(
          cardId: 'card_g_par',
          title: 'Parent guard',
          initialState: BoardCardState.done,
        ))
            .value!;
        final child = (await coordinator.createCard(
          cardId: 'card_g_ch',
          title: 'Child guard',
          parentTaskId: parent.cardId,
          initialState: BoardCardState.done,
        ))
            .value!;

        // 1. deleteCard(done, abandonChange: true) or archiveCard(done, abandonChange: true) -> EINVAL: CANNOT_ABANDON_INTEGRATED_CHANGE.
        final abandonDone = await coordinator.archiveCard(
          child.cardId,
          abandonChange: true,
        );
        expect(abandonDone.ok, isFalse);
        expect(abandonDone.error!.code, SyscallErrorCode.einval);
        expect(abandonDone.error!.reason, 'CANNOT_ABANDON_INTEGRATED_CHANGE');

        // 2. deleteCard(parent) -> ECONFLICT: TASK_HAS_DESCENDANTS.
        final delParBefore = await coordinator.deleteCard(parent.cardId);
        expect(delParBefore.ok, isFalse);
        expect(delParBefore.error!.code, SyscallErrorCode.econflict);
        expect(delParBefore.error!.reason, 'TASK_HAS_DESCENDANTS');

        // 3. archiveCard(parent) while child unarchived -> ECONFLICT: HAS_UNARCHIVED_DESCENDANT_WORKSPACES.
        final archParBlocked = await coordinator.archiveCard(parent.cardId);
        expect(archParBlocked.ok, isFalse);
        expect(archParBlocked.error!.code, SyscallErrorCode.econflict);
        expect(
          archParBlocked.error!.reason,
          'HAS_UNARCHIVED_DESCENDANT_WORKSPACES',
        );

        // 4. Archive child while active probe blocked -> CARD_ACTIVE!
        activeProbeCardId = child.cardId;
        final activeBlock = await coordinator.archiveCard(child.cardId);
        expect(activeBlock.ok, isFalse);
        expect(activeBlock.error!.code, SyscallErrorCode.econflict);
        expect(activeBlock.error!.reason, 'CARD_ACTIVE');
        activeProbeCardId = '';

        // 5. Archive child cleanly -> succeeds AND child record stays;
        // now archiveCard(parent) succeeds, while deleteCard(parent) STILL rejects with TASK_HAS_DESCENDANTS (RV-004)!
        final archChildOk = await coordinator.archiveCard(child.cardId);
        expect(archChildOk.ok, isTrue, reason: '${archChildOk.error}');
        expect(archChildOk.value!.workspaceArchived, isTrue);

        final delParStillBlocked = await coordinator.deleteCard(parent.cardId);
        expect(delParStillBlocked.ok, isFalse);
        expect(delParStillBlocked.error!.reason, 'TASK_HAS_DESCENDANTS');

        final archParOk = await coordinator.archiveCard(parent.cardId);
        expect(archParOk.ok, isTrue, reason: '${archParOk.error}');
        expect(archParOk.value!.workspaceArchived, isTrue);

        // 6. REFERENCED_BY_DEPENDENT_CARDS guard on deleteCard.
        final depA = (await coordinator.createCard(
          cardId: 'card_dep_src',
          title: 'Upstream dep',
          initialState: BoardCardState.ready,
        ))
            .value!;
        await coordinator.createCard(
          cardId: 'card_dep_wait',
          title: 'Waiting dep',
          dependsOnCardIds: <String>[depA.cardId],
          initialState: BoardCardState.backlog,
        );
        final delDepBlocked = await coordinator.deleteCard(depA.cardId);
        expect(delDepBlocked.ok, isFalse);
        expect(delDepBlocked.error!.code, SyscallErrorCode.econflict);
        expect(delDepBlocked.error!.reason, 'REFERENCED_BY_DEPENDENT_CARDS');
      },
    );

    test(
      'restoreAndReconcile skips archived workspaces without WORKSPACE_MISSING_ON_RESTORE, allows focusTask fallback, and recovers interrupted integrating cards safely',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Restart\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        final coord1 = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          autoArchiveOnIntegrated: true,
          resolvePubOffline: false,
        );

        // Card A: fully integrated + archived before restart.
        final cardA = (await coord1.createCard(
          cardId: 'card_rst_arch',
          title: 'Archived card',
          initialState: BoardCardState.review,
        ))
            .value!;
        File(p.join(cardA.workspaceRoot, 'a.txt')).writeAsStringSync('a\n');
        await coord1.syncCardAndCascade(cardA.cardId);
        await coord1.transitionCard(
          cardId: cardA.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coord1.waitForIdle(timeout: const Duration(seconds: 20));
        expect(coord1.getCard(cardA.cardId)!.workspaceArchived, isTrue);

        // Card B: integrated into mainline, then simulated crash while integrationStatus == integrating.
        final cardB = (await coord1.createCard(
          cardId: 'card_rst_reached',
          title: 'Reached integrating crash',
          initialState: BoardCardState.review,
        ))
            .value!;
        File(p.join(cardB.workspaceRoot, 'b.txt')).writeAsStringSync('b\n');
        await coord1.syncCardAndCascade(cardB.cardId);
        await coord1.transitionCard(
          cardId: cardB.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coord1.waitForIdle(timeout: const Duration(seconds: 20));
        // Flip saved card back to integrating (simulating crash right after merge before final save).
        final savedB = coord1.getCard(cardB.cardId)!;
        await coord1.store.save(
          savedB.copyWith(
            integrationStatus: BoardIntegrationStatus.integrating,
            workspaceArchived: false,
          ),
        );

        // Card C: NOT yet in mainline, simulated crash while integrationStatus == integrating.
        final coordManual = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          autoArchiveOnIntegrated: false,
          resolvePubOffline: false,
        );
        final cardC = (await coordManual.createCard(
          cardId: 'card_rst_unmerged',
          title: 'Unmerged integrating crash',
          initialState: BoardCardState.done,
        ))
            .value!;
        File(p.join(cardC.workspaceRoot, 'c.txt')).writeAsStringSync('c\n');
        await coordManual.syncCardAndCascade(cardC.cardId);
        await coordManual.store.save(
          coordManual.getCard(cardC.cardId)!.copyWith(
                integrationStatus: BoardIntegrationStatus.integrating,
              ),
        );

        await coord1.dispose();
        await coordManual.dispose();

        // Restart fresh coordinator & run restoreAndReconcile().
        final coord2 = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          autoArchiveOnIntegrated: true,
          resolvePubOffline: false,
        );
        addTearDown(coord2.dispose);
        final restoreRes = await coord2.restoreAndReconcile();
        expect(restoreRes, isNotEmpty);

        // Card A survived with workspaceArchived == true, NO blocked/WORKSPACE_MISSING_ON_RESTORE, NO WS recreated.
        final restoredA = coord2.getCard(cardA.cardId)!;
        expect(restoredA.state, BoardCardState.done);
        expect(restoredA.workspaceArchived, isTrue);
        expect(restoredA.diagnosticReason, isNull);
        expect(Directory(restoredA.workspaceRoot).existsSync(), isFalse);

        // focusTask & syncCardAndCascade & listTasksRefreshed work on archived card (RV-006)!
        final focusA = await coord2.ledger.focusTask(taskId: cardA.cardId);
        expect(focusA.ok, isTrue, reason: '${focusA.error}');
        expect(focusA.value!.diff, contains('a.txt'));
        final syncA = await coord2.syncCardAndCascade(cardA.cardId);
        expect(syncA.ok, isTrue, reason: '${syncA.error}');
        final listRes = await coord2.ledger.listTasksRefreshed();
        expect(listRes.ok, isTrue, reason: '${listRes.error}');

        // Card B converged cleanly to integrated + auto-archived!
        final restoredB = coord2.getCard(cardB.cardId)!;
        expect(restoredB.state, BoardCardState.done);
        expect(restoredB.integrationStatus, BoardIntegrationStatus.integrated);
        expect(restoredB.workspaceArchived, isTrue);

        // Card C did NOT auto-retry; stopped safely at needs_input with INTEGRATION_INTERRUPTED_ON_RESTART.
        final restoredC = coord2.getCard(cardC.cardId)!;
        expect(restoredC.state, BoardCardState.needsInput);
        expect(
          restoredC.diagnosticReason,
          PendingInputPrompt.reasonIntegrationInterruptedOnRestart,
        );
        expect(
          restoredC.pendingInput?.escalationReason,
          PendingInputPrompt.reasonIntegrationInterruptedOnRestart,
        );
        expect(restoredC.pendingInput?.requestedAtUtc, isNotEmpty);

        // Manual retryIntegrateCard recovers Card C!
        final retryC = await coord2.retryIntegrateCard(cardId: cardC.cardId);
        expect(retryC.ok, isTrue, reason: '${retryC.error}');
        await coord2.waitForIdle(timeout: const Duration(seconds: 20));
        expect(
          coord2.getCard(cardC.cardId)!.integrationStatus,
          BoardIntegrationStatus.integrated,
        );
        expect(File(p.join(repo.path, 'c.txt')).existsSync(), isTrue);
      },
    );
  });
}
