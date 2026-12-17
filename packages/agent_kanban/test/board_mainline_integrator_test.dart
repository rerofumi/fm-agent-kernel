import 'dart:async';
import 'dart:io';

import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BoardActorType, BoardCard, BoardCardState, BoardCoordinator, BoardCoordinatorRegistry, BoardEvent, BoardEventKind, BoardIntegrationStatus, BoardMainlineIntegrator, PendingInputPrompt;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('WP-2 [D-1809]/[D-1810] BoardMainlineIntegrator & Conflict Escalation', () {
    test(
      'preserves autoIntegrateOnDone defaults (Mode A false, Mode B true, Registry true, explicit override)',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Init\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(personas: const <String>['implementer']);

        final modeACoord = BoardCoordinator(
          defaultTargetWorkspaceDir: repo.path,
          resolvePubOffline: false,
        );
        addTearDown(modeACoord.dispose);
        expect(modeACoord.autoIntegrateOnDone, isFalse);

        final modeBCoord = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          resolvePubOffline: false,
        );
        addTearDown(modeBCoord.dispose);
        expect(modeBCoord.autoIntegrateOnDone, isTrue);

        final explicitOff = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          resolvePubOffline: false,
        );
        addTearDown(explicitOff.dispose);
        expect(explicitOff.autoIntegrateOnDone, isFalse);

        final registry = BoardCoordinatorRegistry();
        addTearDown(registry.disposeAll);
        final regModeACoord = registry.getOrCreate(
          targetWorkspaceDir: repo.path,
          resolvePubOffline: false,
        );
        expect(regModeACoord.autoIntegrateOnDone, isTrue);
      },
    );

    test(
      'serializes parallel done cards per repo with deterministic Kind priority (plan -> wp -> acceptance), skips empty cards, and honors 3-layer idempotency',
      () async {
        final repo = initTempJjRepo(
          initialFiles: <String, String>{
            'README.md': '# Main\n',
            'docs/plan_index.md':
                '| plan | tier | summary | state | completed | notes |\n'
                    '| --- | --- | --- | --- | --- | --- |\n'
                    '| `plan_20261216_order` | Light | Order test | ready | — | init |\n',
            'docs/plan_20261216_order/90_status.md': 'tier: Light\n'
                'state: ready\n'
                'worklog: disabled\n\n'
                '## REQの実装・受け入れ\n'
                '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                '| REQ-01 | Test | D-01 | 今回実装 | test | E1 | WP-1 | implemented | ok | pass |\n',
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
          autoArchiveOnIntegrated: false,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final events = <BoardEvent>[];
        final sub = coordinator.events.listen(events.add);
        addTearDown(sub.cancel);

        // Create cards in reverse Kind order (`acceptance`, `wp`, `plan`, plus `empty`).
        final accCard = (await coordinator.createCard(
          cardId: 'card_acc',
          title: 'Acceptance card',
          acceptanceCriteria:
              'Plan: docs/plan_20261216_order | Kind: acceptance\nVerify all',
          initialState: BoardCardState.review,
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
        ))
            .value!;
        final wpCard = (await coordinator.createCard(
          cardId: 'card_wp',
          title: 'WP card',
          acceptanceCriteria:
              'Plan: docs/plan_20261216_order | Kind: wp\nWrite feature',
          initialState: BoardCardState.review,
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
        ))
            .value!;
        final planCard = (await coordinator.createCard(
          cardId: 'card_plan',
          title: 'Plan card',
          acceptanceCriteria:
              'Plan: docs/plan_20261216_order | Kind: plan\nWrite plan',
          initialState: BoardCardState.review,
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
        ))
            .value!;
        final emptyCard = (await coordinator.createCard(
          cardId: 'card_empty',
          title: 'Empty noop card',
          initialState: BoardCardState.review,
          assigneePersonaId: 'implementer',
          reviewerPersonaId: 'reviewer',
        ))
            .value!;

        File(p.join(planCard.workspaceRoot, 'plan_note.txt'))
            .writeAsStringSync('plan\n');
        File(p.join(wpCard.workspaceRoot, 'feature.txt'))
            .writeAsStringSync('feature\n');
        // Acceptance updates 90_status.md to state: accepting.
        final statusPath = p.join(
          accCard.workspaceRoot,
          'docs',
          'plan_20261216_order',
          '90_status.md',
        );
        File(statusPath).writeAsStringSync(
          File(statusPath)
              .readAsStringSync()
              .replaceFirst('state: ready', 'state: accepting'),
        );
        // Sync card workspaces before transition.
        await coordinator.syncCardAndCascade(planCard.cardId);
        await coordinator.syncCardAndCascade(wpCard.cardId);
        await coordinator.syncCardAndCascade(accCard.cardId);

        // Enqueue emptyCard first (occupies repo queue while remaining 3 enter the queue),
        // then transition acceptance -> wp -> plan in reverse order so queued priority
        // (`plan` -> `wp` -> `acceptance`) runs deterministically and plan/wp are in mainline before acceptance finalizer runs.
        final emptyTxFuture = coordinator.transitionCard(
          cardId: emptyCard.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await emptyTxFuture;
        await Future.wait(<Future<Object?>>[
          coordinator.transitionCard(
            cardId: accCard.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.human,
          ),
          coordinator.transitionCard(
            cardId: wpCard.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.human,
          ),
          coordinator.transitionCard(
            cardId: planCard.cardId,
            toState: BoardCardState.done,
            actorType: BoardActorType.human,
          ),
        ]);

        await coordinator.waitForIdle(timeout: const Duration(seconds: 30));
        expect(coordinator.isIdle, isTrue);
        expect(coordinator.statusSummary()['integratorIdle'], isTrue);
        expect(coordinator.statusSummary()['integratingCardCount'], 0);
        expect(coordinator.statusSummary()['queuedIntegrationCount'], 0);

        final accState = coordinator.getCard(accCard.cardId)!;
        expect(
          accState.state,
          BoardCardState.done,
          reason:
              'acc state=${accState.state} int=${accState.integrationStatus} diag=${accState.diagnosticReason} prompt=${accState.pendingInput?.question} ctx=${accState.pendingInput?.contextSummary} events=${events.map((e) => '${e.kind.name}:${e.cardId}:${e.details}')}',
        );
        expect(accState.finalizerCommitId, isNotNull);
        final integratedOrder = events
            .where((e) => e.kind == BoardEventKind.cardIntegrated)
            .map((e) => e.cardId)
            .toList(growable: false);
        expect(integratedOrder, equals(<String>['card_empty', 'card_plan', 'card_wp', 'card_acc']));

        expect(
          coordinator.getCard(emptyCard.cardId)!.integrationStatus,
          BoardIntegrationStatus.skippedEmpty,
        );
        expect(
          coordinator.getCard(planCard.cardId)!.integrationStatus,
          BoardIntegrationStatus.integrated,
        );
        expect(
          coordinator.getCard(wpCard.cardId)!.integrationStatus,
          BoardIntegrationStatus.integrated,
        );

        // Layer 1 + Layer 2 + Layer 3 idempotency: duplicate enqueueAndWait does NOT create duplicate commits.
        final logBefore = mustRunJjSync(
          repo.path,
          <String>['log', '--no-graph', '-r', '::@', '-T', 'commit_id ++ "\\n"'],
        ).stdout as String;

        final dupResults = await Future.wait(<Future<SyscallResult<BoardCard>>>[
          coordinator.integrator.enqueueAndWait(wpCard.cardId),
          coordinator.integrator.enqueueAndWait(wpCard.cardId),
        ]);
        expect(dupResults.every((r) => r.ok), isTrue);

        final logAfter = mustRunJjSync(
          repo.path,
          <String>['log', '--no-graph', '-r', '::@', '-T', 'commit_id ++ "\\n"'],
        ).stdout as String;
        expect(logAfter, equals(logBefore));
      },
    );

    test(
      'prioritizes queued cards by parent-before-child and Kind (plan -> wp -> acceptance)',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'README.md': '# Priority\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: false,
          autoArchiveOnIntegrated: false,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final events = <BoardEvent>[];
        final sub = coordinator.events.listen(events.add);
        addTearDown(sub.cancel);

        // Create: blocker (runs first to occupy repo queue), child (stacked on parent), parent, acceptance, plan.
        final blocker = (await coordinator.createCard(
          cardId: 'c_blocker',
          title: 'Blocker',
          initialState: BoardCardState.done,
        ))
            .value!;
        final parent = (await coordinator.createCard(
          cardId: 'c_parent',
          title: 'Parent WP',
          acceptanceCriteria: 'Plan: docs/plan_20261216_p | Kind: wp',
          initialState: BoardCardState.done,
        ))
            .value!;
        final child = (await coordinator.createCard(
          cardId: 'c_child',
          title: 'Child WP',
          parentTaskId: parent.cardId,
          acceptanceCriteria: 'Plan: docs/plan_20261216_p | Kind: wp',
          initialState: BoardCardState.done,
        ))
            .value!;
        final plan = (await coordinator.createCard(
          cardId: 'c_plan',
          title: 'Plan card',
          acceptanceCriteria: 'Plan: docs/plan_20261216_p | Kind: plan',
          initialState: BoardCardState.done,
        ))
            .value!;

        // Snapshot child workspace before parent edit so parent rebase won't conflict with unsnapshotted child edits.
        File(p.join(blocker.workspaceRoot, 'b.txt')).writeAsStringSync('b\n');
        File(p.join(child.workspaceRoot, 'c.txt')).writeAsStringSync('c\n');
        File(p.join(plan.workspaceRoot, 'pl.txt')).writeAsStringSync('pl\n');
        await coordinator.syncCardAndCascade(blocker.cardId);
        await coordinator.syncCardAndCascade(child.cardId);
        await coordinator.syncCardAndCascade(plan.cardId);
        File(p.join(parent.workspaceRoot, 'p.txt')).writeAsStringSync('p\n');
        await coordinator.syncCardAndCascade(parent.cardId);

        // Enqueue blocker first, then child, parent, plan while blocker holds the queue.
        final fBlocker = coordinator.integrator.enqueueAndWait(blocker.cardId);
        final fChild = coordinator.integrator.enqueueAndWait(child.cardId);
        final fParent = coordinator.integrator.enqueueAndWait(parent.cardId);
        final fPlan = coordinator.integrator.enqueueAndWait(plan.cardId);

        final results = await Future.wait(<Future<SyscallResult<BoardCard>>>[
          fBlocker,
          fChild,
          fParent,
          fPlan,
        ]);
        for (final r in results) {
          expect(r.ok, isTrue, reason: '${r.error}');
        }
        await coordinator.waitForIdle(timeout: const Duration(seconds: 30));

        final order = events
            .where((e) => e.kind == BoardEventKind.cardIntegrated)
            .map((e) => e.cardId)
            .toList(growable: false);
        expect(order.first, equals('c_blocker'));
        // Queued items must execute in order: plan (rank 0) -> parent (rank 1, parent before child) -> child.
        expect(order.sublist(1), equals(<String>['c_plan', 'c_parent', 'c_child']));
      },
    );

    test(
      'Pattern B-1 base conflict protects mainline @, transitions done -> conflict, notifies chat, and retryIntegrateCard finishes 1a FF after resolution',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'shared.txt': 'base\n'},
          initialCommit: true,
        );
        final botHome = initTempBotHome(
          personas: const <String>['implementer', 'reviewer'],
        );
        final notifications = <ChatTimelineEntry>[];

        final coordinator = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo.path,
          autoIntegrateOnDone: true,
          autoArchiveOnIntegrated: true,
          onChatNotification: notifications.add,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final events = <BoardEvent>[];
        final sub = coordinator.events.listen(events.add);
        addTearDown(sub.cancel);

        // Card 1 & Card 2 both modify shared.txt differently.
        final card1 = (await coordinator.createCard(
          cardId: 'card_c1',
          title: 'Card 1',
          initialState: BoardCardState.review,
          originChatContextId: 'chat:direct:implementer',
          originPersonaId: 'implementer',
        ))
            .value!;
        final card2 = (await coordinator.createCard(
          cardId: 'card_c2',
          title: 'Card 2',
          initialState: BoardCardState.review,
          originChatContextId: 'chat:direct:implementer',
          originPersonaId: 'implementer',
        ))
            .value!;

        File(p.join(card1.workspaceRoot, 'shared.txt'))
            .writeAsStringSync('from card 1\n');
        File(p.join(card2.workspaceRoot, 'shared.txt'))
            .writeAsStringSync('from card 2\n');
        await coordinator.syncCardAndCascade(card1.cardId);
        await coordinator.syncCardAndCascade(card2.cardId);

        // Card 1 integrates cleanly first.
        await coordinator.transitionCard(
          cardId: card1.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));
        expect(
          File(p.join(repo.path, 'shared.txt')).readAsStringSync(),
          equals('from card 1\n'),
        );

        final notifCountBeforeConflict = notifications.length;
        // Normal done should NOT emit an extra integrator notification!
        expect(notifCountBeforeConflict, equals(1));

        // Card 2 conflicts with mainline base -> Pattern B-1 isolation.
        await coordinator.transitionCard(
          cardId: card2.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        // Mainline remains untouched and conflict-free!
        expect(
          File(p.join(repo.path, 'shared.txt')).readAsStringSync(),
          equals('from card 1\n'),
        );
        final mainHeadConflict = (mustRunJjSync(
          repo.path,
          <String>['log', '--no-graph', '-r', '@', '-T', 'conflict'],
        ).stdout as String)
            .trim();
        expect(mainHeadConflict, equals('false'));

        // Card 2 transitioned to `conflict` with ws-card-card_c2 preserved.
        final escalated = coordinator.getCard(card2.cardId)!;
        expect(escalated.state, BoardCardState.conflict);
        expect(escalated.integrationStatus, BoardIntegrationStatus.conflict);
        expect(escalated.hasConflicts, isTrue);
        expect(escalated.conflictedFiles, contains('/workspace/shared.txt'));
        expect(escalated.workspaceArchived, isFalse);
        expect(Directory(escalated.workspaceRoot).existsSync(), isTrue);
        expect(
          events.any(
            (e) =>
                e.kind == BoardEventKind.cardIntegrationFailed &&
                e.cardId == card2.cardId,
          ),
          isTrue,
        );

        // Chat notification emitted on conflict escalation with retry_integrate action.
        expect(
          notifications.any(
            (n) =>
                n.metadata['cardId'] == card2.cardId &&
                n.metadata['toState'] == 'conflict' &&
                (n.metadata['availableActions'] as List<dynamic>)
                    .contains('retry_integrate'),
          ),
          isTrue,
        );

        // Retry while conflicts remain -> ECONFLICT: CARD_STILL_HAS_CONFLICTS.
        final stillConflicted = await coordinator.retryIntegrateCard(
          cardId: card2.cardId,
        );
        expect(stillConflicted.ok, isFalse);
        expect(stillConflicted.error!.code, SyscallErrorCode.econflict);
        expect(stillConflicted.error!.reason, 'CARD_STILL_HAS_CONFLICTS');

        // Resolve conflict inside card 2 workspace and retry -> succeeds via 1a FF!
        File(p.join(escalated.workspaceRoot, 'shared.txt'))
            .writeAsStringSync('merged card 1 + card 2\n');
        await coordinator.syncCardAndCascade(card2.cardId);

        final retryRes = await coordinator.retryIntegrateCard(
          cardId: card2.cardId,
        );
        expect(retryRes.ok, isTrue, reason: '${retryRes.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final doneCard2 = coordinator.getCard(card2.cardId)!;
        expect(doneCard2.state, BoardCardState.done);
        expect(doneCard2.integrationStatus, BoardIntegrationStatus.integrated);
        expect(doneCard2.hasConflicts, isFalse);
        expect(doneCard2.workspaceArchived, isTrue);
        expect(
          File(p.join(repo.path, 'shared.txt')).readAsStringSync(),
          equals('merged card 1 + card 2\n'),
        );
      },
    );

    test(
      'rejects retryIntegrateCard on pre-approval conflict card (SoD boundary) and handles human dirty @ conflict via needs_input',
      () async {
        final repo = initTempJjRepo(
          initialFiles: const <String, String>{'wip.txt': 'base\n'},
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

        // 1. Pre-approval `conflict` card (never approved) must be rejected by retryIntegrateCard.
        final preApproval = (await coordinator.createCard(
          cardId: 'card_pre_approval',
          title: 'Pre-approval conflict',
          initialState: BoardCardState.inProgress,
        ))
            .value!;
        await coordinator.transitionCard(
          cardId: preApproval.cardId,
          toState: BoardCardState.conflict,
          actorType: BoardActorType.system,
          comment: 'Conflict during impl',
        );
        final sodReject = await coordinator.retryIntegrateCard(
          cardId: preApproval.cardId,
        );
        expect(sodReject.ok, isFalse);
        expect(sodReject.error!.code, SyscallErrorCode.econflict);
        expect(sodReject.error!.reason, 'INVALID_BOARD_TRANSITION');

        // 2. Human uncommitted WIP `H` on mainline `@` conflicting with card edit -> `done -> needs_input`.
        final card = (await coordinator.createCard(
          cardId: 'card_dirty_at',
          title: 'Dirty @ conflict card',
          initialState: BoardCardState.review,
        ))
            .value!;
        File(p.join(card.workspaceRoot, 'wip.txt'))
            .writeAsStringSync('card change\n');
        await coordinator.syncCardAndCascade(card.cardId);

        // Now human writes uncommitted conflicting edit to mainline @.
        File(p.join(repo.path, 'wip.txt'))
            .writeAsStringSync('human uncommitted wip\n');
        mustRunJjSync(repo.path, const <String>['status']);

        await coordinator.transitionCard(
          cardId: card.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        // Human uncommitted @ must remain untouched!
        expect(
          File(p.join(repo.path, 'wip.txt')).readAsStringSync(),
          equals('human uncommitted wip\n'),
        );
        final needsInputCard = coordinator.getCard(card.cardId)!;
        expect(needsInputCard.state, BoardCardState.needsInput);
        expect(
          needsInputCard.diagnosticReason,
          PendingInputPrompt.reasonMainlineWorkingCopyConflict,
        );
        expect(needsInputCard.pendingInput, isNotNull);
        expect(
          needsInputCard.pendingInput!.escalationReason,
          PendingInputPrompt.reasonMainlineWorkingCopyConflict,
        );
        expect(needsInputCard.workspaceArchived, isFalse);

        // Human reverts/stashes uncommitted @ edit, then retries integration -> succeeds!
        mustRunJjSync(repo.path, const <String>['restore', 'wip.txt']);
        final retryRes = await coordinator.retryIntegrateCard(
          cardId: card.cardId,
        );
        expect(retryRes.ok, isTrue, reason: '${retryRes.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final doneCard = coordinator.getCard(card.cardId)!;
        expect(doneCard.state, BoardCardState.done);
        expect(doneCard.integrationStatus, BoardIntegrationStatus.integrated);
        expect(doneCard.pendingInput, isNull);
        expect(
          File(p.join(repo.path, 'wip.txt')).readAsStringSync(),
          equals('card change\n'),
        );
      },
    );
  });
}
