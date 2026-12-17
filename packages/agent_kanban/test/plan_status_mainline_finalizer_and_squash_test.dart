import 'dart:convert';
import 'dart:io';

import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart' hide BoardActorType, BoardCardState, BoardCoordinator, BoardEvent, BoardEventKind, BoardIntegrationStatus, PendingInputPrompt, PlanStatusMainlineFinalizer;
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void main() {
  group('WP-2 [D-1814]/[D-1815] PlanStatusMainlineFinalizer & Approval-Gated Plan Squash', () {
    test(
      'Finalizer closes 90_status.md and docs/plan_index.md in canonical templates_receipt_90 format via path-scoped commit while preserving progress/* and dirty @ WIP',
      () async {
        final fixedNow = DateTime.utc(2026, 12, 16, 9, 30, 0);
        final repo = initTempJjRepo(
          initialFiles: <String, String>{
            'README.md': '# Main\n',
            'docs/plan_index.md':
                '| plan | tier | summary | state | completed | notes |\n'
                    '| --- | --- | --- | --- | --- | --- |\n'
                    '| `plan_20261216_fin` | Standard | Finalizer test | accepting | — | active |\n'
                    '| `plan_20261201_old` | Light | Other plan | done | 2026-12-01 | ok |\n',
            'docs/plan_20261216_fin/90_status.md': '- state: accepting\n'
                'tier: Standard\n\n'
                '## REQの実装・受け入れ\n'
                '| REQ | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                '| REQ-01 | Feature | D-01 | **`今回実装`** | dart test | E1 | WP-1 | `implemented` | ok | **`pass`** |\n'
                '| REQ-02 | Kept | — | `今回スコープ外` | — | — | — | — | — | — |\n\n'
                '## 本流統合状態\n'
                '- **統合状態**: `統合待ち`\n',
            'docs/plan_20261216_fin/progress/wp_1.md': '# WP-1 progress log\nKEEP_UNTOUCHED\n',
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
          autoArchiveOnIntegrated: true,
          resolvePubOffline: false,
          clock: () => fixedNow,
        );
        addTearDown(coordinator.dispose);

        final wpCard = (await coordinator.createCard(
          cardId: 'card_fin_wp',
          title: 'WP-1 feature',
          acceptanceCriteria: 'Plan: docs/plan_20261216_fin | Kind: wp',
          initialState: BoardCardState.review,
        ))
            .value!;
        final accCard = (await coordinator.createCard(
          cardId: 'card_fin_acc',
          title: 'Acceptance closeout',
          acceptanceCriteria: 'Plan: docs/plan_20261216_fin | Kind: acceptance',
          initialState: BoardCardState.review,
        ))
            .value!;

        File(p.join(wpCard.workspaceRoot, 'lib_feat.txt'))
            .writeAsStringSync('feat\n');
        File(p.join(accCard.workspaceRoot, 'acc_note.txt'))
            .writeAsStringSync('verified\n');
        await coordinator.syncCardAndCascade(wpCard.cardId);
        await coordinator.syncCardAndCascade(accCard.cardId);

        // Human leaves unrelated uncommitted WIP on mainline `@`.
        File(p.join(repo.path, 'unrelated_wip.txt'))
            .writeAsStringSync('do not commit me\n');

        await coordinator.transitionCard(
          cardId: wpCard.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.transitionCard(
          cardId: accCard.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 30));

        final doneAcc = coordinator.getCard(accCard.cardId)!;
        expect(doneAcc.state, BoardCardState.done);
        expect(doneAcc.integrationStatus, BoardIntegrationStatus.integrated);
        expect(doneAcc.finalizerCommitId, isNotNull, reason: 'doneAcc=${doneAcc.toJson()}');
        expect(doneAcc.finalizerChangeId, isNotNull);
        expect(doneAcc.workspaceArchived, isTrue);

        // Verify canonical templates_receipt_90.md formatting in 90_status.md (RV-003).
        final statusText = File(
          p.join(repo.path, 'docs', 'plan_20261216_fin', '90_status.md'),
        ).readAsStringSync();
        expect(RegExp(r'^state:\s*done$', multiLine: true).hasMatch(statusText), isTrue);
        expect(statusText, contains('- **統合状態**:'));
        expect(statusText, contains('- **対象 `changeId`**:'));
        expect(statusText, contains('- **確定 `commitId`**:'));
        expect(statusText, contains('- **統合手段**:'));
        expect(statusText, contains('- **統合者**:'));
        expect(statusText, contains('- **統合後検証結果**:'));

        // progress/*.md untouched & docs/plan_index.md updated to `done` with UTC YYYY-MM-DD.
        expect(
          File(p.join(repo.path, 'docs', 'plan_20261216_fin', 'progress', 'wp_1.md'))
              .readAsStringSync(),
          equals('# WP-1 progress log\nKEEP_UNTOUCHED\n'),
        );
        final planIndexText = File(p.join(repo.path, 'docs', 'plan_index.md'))
            .readAsStringSync();
        expect(planIndexText, contains('| `plan_20261216_fin` | Standard | Finalizer test | done | 2026-12-16 |'));
        expect(planIndexText, contains('| `plan_20261201_old` | Light | Other plan | done | 2026-12-01 |'));

        // Unrelated dirty @ WIP must remain uncommitted on @!
        expect(
          File(p.join(repo.path, 'unrelated_wip.txt')).readAsStringSync(),
          equals('do not commit me\n'),
        );
        final statusOut = (mustRunJjSync(
          repo.path,
          const <String>['diff', '--summary', '-r', '@'],
        ).stdout as String);
        expect(statusOut, contains('unrelated_wip.txt'));
        expect(statusOut, isNot(contains('90_status.md')));
        expect(statusOut, isNot(contains('plan_index.md')));
      },
    );

    test(
      'Finalizer fails closed with ZERO writes on unmet REQ or dirty @ conflict, escalates done -> needs_input (PLAN_FINALIZER_FAILED), and recovers via retryIntegrateCard',
      () async {
        const initialStatus = 'tier: Light\n'
            'state: accepting\n'
            'worklog: disabled\n\n'
            '## REQの実装・受け入れ\n'
            '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
            '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
            '| REQ-01 | Fail first | D-01 | 今回実装 | test | E1 | WP-1 | implemented | failing | fail |\n';
        const initialPlanIndex =
            '| plan | tier | summary | state | completed | notes |\n'
            '| --- | --- | --- | --- | --- | --- |\n'
            '| `plan_20261216_fail` | Light | Fail closed | accepting | — | wip |\n';

        final repo = initTempJjRepo(
          initialFiles: const <String, String>{
            'README.md': '# FailClosed\n',
            'docs/plan_index.md': initialPlanIndex,
            'docs/plan_20261216_fail/90_status.md': initialStatus,
          },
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

        final accCard = (await coordinator.createCard(
          cardId: 'card_fc_acc',
          title: 'Accept fail closed',
          acceptanceCriteria: 'Plan: docs/plan_20261216_fail | Kind: acceptance',
          initialState: BoardCardState.review,
          originChatContextId: 'chat:direct:implementer',
          originPersonaId: 'implementer',
        ))
            .value!;

        File(p.join(accCard.workspaceRoot, 'notes.txt'))
            .writeAsStringSync('evidence\n');
        await coordinator.syncCardAndCascade(accCard.cardId);

        await coordinator.transitionCard(
          cardId: accCard.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        // Escalated to needs_input; files untouched (0-byte modification); WS preserved.
        final failedCard = coordinator.getCard(accCard.cardId)!;
        expect(failedCard.state, BoardCardState.needsInput);
        expect(
          failedCard.diagnosticReason,
          PendingInputPrompt.reasonPlanFinalizerFailed,
        );
        expect(
          failedCard.pendingInput?.escalationReason,
          PendingInputPrompt.reasonPlanFinalizerFailed,
        );
        expect(failedCard.pendingInput?.requestedAtUtc, isNotEmpty);
        expect(failedCard.finalizerCommitId, isNull);
        expect(failedCard.workspaceArchived, isFalse);

        expect(
          File(p.join(repo.path, 'docs', 'plan_20261216_fail', '90_status.md'))
              .readAsStringSync(),
          equals(initialStatus),
        );
        expect(
          File(p.join(repo.path, 'docs', 'plan_index.md')).readAsStringSync(),
          equals(initialPlanIndex),
        );
        expect(
          notifications.any(
            (n) =>
                n.metadata['cardId'] == accCard.cardId &&
                (n.metadata['availableActions'] as List<dynamic>)
                    .contains('retry_integrate'),
          ),
          isTrue,
        );

        // Fix 90_status.md and commit it cleanly on mainline, then retryIntegrateCard!
        final statusFile = File(
          p.join(repo.path, 'docs', 'plan_20261216_fail', '90_status.md'),
        );
        statusFile.writeAsStringSync(
          initialStatus.replaceFirst('| fail |', '| pass |'),
        );
        mustRunJjSync(repo.path, const <String>['commit', '-m', 'fix REQ-01 pass']);

        final retryRes = await coordinator.retryIntegrateCard(
          cardId: accCard.cardId,
        );
        expect(retryRes.ok, isTrue, reason: '${retryRes.error}');
        await coordinator.waitForIdle(timeout: const Duration(seconds: 20));

        final recovered = coordinator.getCard(accCard.cardId)!;
        expect(recovered.state, BoardCardState.done);
        expect(recovered.finalizerCommitId, isNotNull);
        expect(recovered.workspaceArchived, isTrue);
        expect(
          statusFile.readAsStringSync(),
          contains('state: done'),
        );
      },
    );

    test(
      'squashPlanCommits enforces ApprovalGate, rejects denials & unsafe ranges, detects stale state lock-free during approval wait, squashes to 1 commit, audits, and keeps diffForTask working',
      () async {
        final repo = initTempJjRepo(
          initialFiles: <String, String>{
            'README.md': '# SquashRepo\n',
            'docs/plan_index.md':
                '| plan | tier | summary | state | completed | notes |\n'
                    '| --- | --- | --- | --- | --- | --- |\n'
                    '| `plan_20261216_sq` | Light | Squash test | accepting | — | active |\n',
            'docs/plan_20261216_sq/90_status.md': 'tier: Light\n'
                'state: accepting\n'
                'worklog: disabled\n\n'
                '## REQの実装・受け入れ\n'
                '| ID | Requirement summary | 対象設計ID | 状態 | Verification method | Evidence class | WP | Implementer state | Evidence | Acceptance |\n'
                '| --- | --- | --- | --- | --- | --- | --- | --- | --- | --- |\n'
                '| REQ-01 | S1 | D-01 | 今回実装 | test | E1 | WP-1 | implemented | ok | pass |\n\n'
                '## 本流統合状態\n'
                '- **統合状態**: `待ち`\n',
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
          autoArchiveOnIntegrated: true,
          resolvePubOffline: false,
        );
        addTearDown(coordinator.dispose);

        final events = <BoardEvent>[];
        final sub = coordinator.events.listen(events.add);
        addTearDown(sub.cancel);

        final c1 = (await coordinator.createCard(
          cardId: 'card_sq_1',
          title: 'Squash WP 1',
          acceptanceCriteria: 'Plan: docs/plan_20261216_sq | Kind: wp',
          initialState: BoardCardState.review,
        ))
            .value!;
        final c2 = (await coordinator.createCard(
          cardId: 'card_sq_2',
          title: 'Squash WP 2',
          acceptanceCriteria: 'Plan: docs/plan_20261216_sq | Kind: wp',
          initialState: BoardCardState.review,
        ))
            .value!;
        final cAcc = (await coordinator.createCard(
          cardId: 'card_sq_acc',
          title: 'Squash Acc',
          acceptanceCriteria: 'Plan: docs/plan_20261216_sq | Kind: acceptance',
          initialState: BoardCardState.review,
        ))
            .value!;

        File(p.join(c1.workspaceRoot, 's1.txt')).writeAsStringSync('s1\n');
        File(p.join(c2.workspaceRoot, 's2.txt')).writeAsStringSync('s2\n');
        File(p.join(cAcc.workspaceRoot, 'sa.txt')).writeAsStringSync('sa\n');
        await coordinator.syncCardAndCascade(c1.cardId);
        await coordinator.syncCardAndCascade(c2.cardId);
        await coordinator.syncCardAndCascade(cAcc.cardId);

        for (final id in <String>[c1.cardId, c2.cardId, cAcc.cardId]) {
          await coordinator.transitionCard(
            cardId: id,
            toState: BoardCardState.done,
            actorType: BoardActorType.human,
          );
        }
        await coordinator.waitForIdle(timeout: const Duration(seconds: 30));

        expect(coordinator.getCard(cAcc.cardId)!.finalizerCommitId, isNotNull);

        // 1. Missing ApprovalGate -> EPERM: APPROVAL_GATE_REQUIRED.
        final noGateRes = await coordinator.squashPlanCommits(
          planDir: 'docs/plan_20261216_sq',
          approvalGate: null,
          sessionId: 'sess_squash_test',
        );
        expect(noGateRes.ok, isFalse);
        expect(noGateRes.error!.code, SyscallErrorCode.eperm);
        expect(noGateRes.error!.reason, 'APPROVAL_GATE_REQUIRED');

        // 2. User denial -> EPERM: APPROVAL_DENIED + AuditDecision.deniedByUser.
        final denySink = InMemoryAuditLogSink();
        final denyAudit = AuditLogger(
          workspaceHostRoot: repo.path,
          sessionId: 'sess_squash_deny',
          sink: denySink,
        );
        final denyGate = ApprovalGate(
          handler: PolicyApprovalHandler.alwaysReject(),
        );
        final deniedRes = await coordinator.squashPlanCommits(
          planDir: 'docs/plan_20261216_sq',
          approvalGate: denyGate,
          auditLogger: denyAudit,
          sessionId: 'sess_squash_deny',
        );
        expect(deniedRes.ok, isFalse);
        expect(deniedRes.error!.code, SyscallErrorCode.eperm);
        expect(deniedRes.error!.reason, 'APPROVAL_DENIED');
        expect(
          denySink.syscallsLines.map((l) => jsonDecode(l) as Map<String, dynamic>),
          anyElement(
            predicate<Map<String, dynamic>>(
              (m) =>
                  m['syscallName'] == 'board_plan_squash' &&
                  m['decision'] == AuditDecision.deniedByUser.wireValue,
            ),
          ),
        );

        // 3. Stale-state detection & lock-freedom proof during ApprovalGate.evaluate()!
        var locksFreeDuringApproval = false;
        final staleGate = ApprovalGate(
          handler: PolicyApprovalHandler((req, token) async {
            expect(req.syscallName, 'board_plan_squash');
            expect(req.requestId, isNotEmpty);
            expect(req.content, isNotEmpty);
            // Mutate board while paused inside ApprovalGate.evaluate: proves _cardMutex is NOT held!
            final sideCard = await coordinator.createCard(
              cardId: 'card_sq_interrupt',
              title: 'Interrupting plan card',
              acceptanceCriteria: 'Plan: docs/plan_20261216_sq | Kind: wp',
              initialState: BoardCardState.backlog,
            );
            locksFreeDuringApproval = sideCard.ok;
            return const ApprovalDecision.allowOnce();
          }),
        );
        final staleRes = await coordinator.squashPlanCommits(
          planDir: 'docs/plan_20261216_sq',
          approvalGate: staleGate,
          sessionId: 'sess_squash_stale',
        );
        expect(locksFreeDuringApproval, isTrue);
        expect(staleRes.ok, isFalse);
        expect(staleRes.error!.code, SyscallErrorCode.econflict);
        expect(staleRes.error!.reason, 'PLAN_SQUASH_STALE_STATE');

        // Clean up interrupting backlog card (abandon its empty change) so only integrated plan commits remain.
        await coordinator.deleteCard('card_sq_interrupt', abandonChange: true);

        // 4. Approved happy-path squash preserving dirty `@` WIP (`human_wip.txt`).
        File(p.join(repo.path, 'human_wip.txt')).writeAsStringSync('keep my wip\n');
        final allowSink = InMemoryAuditLogSink();
        final allowAudit = AuditLogger(
          workspaceHostRoot: repo.path,
          sessionId: 'sess_squash_ok',
          sink: allowSink,
        );
        final allowGate = ApprovalGate(
          handler: PolicyApprovalHandler.alwaysAllow(),
        );
        final okRes = await coordinator.squashPlanCommits(
          cardId: cAcc.cardId,
          message: 'feat(plan_sq): squashed release commit',
          approvalGate: allowGate,
          auditLogger: allowAudit,
          sessionId: 'sess_squash_ok',
        );
        expect(okRes.ok, isTrue, reason: '${okRes.error}');
        final sq = okRes.value!;
        expect(sq.squashedChangeId, isNotEmpty);
        expect(sq.squashedCommitId, isNotEmpty);
        expect(sq.statusMdUpdated, isTrue);
        expect(
          sq.squashedCardIds,
          containsAll(<String>[c1.cardId, c2.cardId, cAcc.cardId]),
        );

        // Human dirty `@` preserved and plan files present on squashed commit `@-`.
        expect(
          File(p.join(repo.path, 'human_wip.txt')).readAsStringSync(),
          equals('keep my wip\n'),
        );
        expect(File(p.join(repo.path, 's1.txt')).existsSync(), isTrue);
        expect(File(p.join(repo.path, 's2.txt')).existsSync(), isTrue);
        expect(File(p.join(repo.path, 'sa.txt')).existsSync(), isTrue);

        // 90_status.md updated with immutable change_id reference (no self-reference cycle).
        final updatedStatusMd = File(
          p.join(repo.path, 'docs', 'plan_20261216_sq', '90_status.md'),
        ).readAsStringSync();
        expect(updatedStatusMd, contains('change_id:${sq.squashedChangeId}'));
        expect(
          updatedStatusMd,
          contains('Plan Squash (1確定コミット圧縮: squashedChangeId=${sq.squashedChangeId})'),
        );

        // All plan cards record squashedChangeId/squashedCommitId, audit & event emitted.
        for (final id in <String>[c1.cardId, c2.cardId, cAcc.cardId]) {
          final updated = coordinator.getCard(id)!;
          expect(updated.squashedChangeId, sq.squashedChangeId);
          expect(updated.squashedCommitId, sq.squashedCommitId);
        }
        expect(
          events.any((e) => e.kind == BoardEventKind.planSquashed),
          isTrue,
        );
        expect(
          allowSink.syscallsLines.map((l) => jsonDecode(l) as Map<String, dynamic>),
          anyElement(
            predicate<Map<String, dynamic>>(
              (m) =>
                  m['syscallName'] == 'board_plan_squash' &&
                  m['decision'] == AuditDecision.approvedByUser.wireValue,
            ),
          ),
        );

        // focusTask / diffForTask still work non-destructively after archive + squash!
        final focusRes = await coordinator.ledger.focusTask(taskId: c1.cardId);
        expect(focusRes.ok, isTrue, reason: '${focusRes.error}');
        expect(focusRes.value!.diff, contains('s1.txt'));

        // 5. Unsafe range check: unrelated commit interleaved between two plan commits -> PLAN_SQUASH_UNSAFE_RANGE.
        final repo2 = initTempJjRepo(
          initialFiles: const <String, String>{
            'README.md': '# Unsafe\n',
            'docs/plan_index.md':
                '| plan | tier | summary | state | completed | notes |\n'
                    '| --- | --- | --- | --- | --- | --- |\n'
                    '| `plan_20261216_u` | Light | Unsafe | accepting | — | wip |\n',
            'docs/plan_20261216_u/90_status.md': 'tier: Light\nstate: accepting\n\n## REQの実装・受け入れ\n| ID | 状態 | Acceptance |\n| --- | --- | --- |\n| R1 | 今回実装 | pass |\n',
          },
          initialCommit: true,
        );
        final coord2 = BoardCoordinator(
          agentHomeDir: botHome.path,
          defaultTargetWorkspaceDir: repo2.path,
          autoIntegrateOnDone: true,
          autoArchiveOnIntegrated: false,
          resolvePubOffline: false,
        );
        addTearDown(coord2.dispose);

        final u1 = (await coord2.createCard(
          cardId: 'card_u1',
          title: 'Plan commit 1',
          acceptanceCriteria: 'Plan: docs/plan_20261216_u | Kind: wp',
          initialState: BoardCardState.review,
        ))
            .value!;
        File(p.join(u1.workspaceRoot, 'u1.txt')).writeAsStringSync('u1\n');
        await coord2.syncCardAndCascade(u1.cardId);
        await coord2.transitionCard(
          cardId: u1.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coord2.waitForIdle(timeout: const Duration(seconds: 15));

        // Interleave an unrelated commit on mainline between u1 and u2.
        File(p.join(repo2.path, 'unrelated_commit.txt'))
            .writeAsStringSync('foreign\n');
        mustRunJjSync(repo2.path, const <String>['commit', '-m', 'unrelated mainline commit']);

        final u2 = (await coord2.createCard(
          cardId: 'card_u2',
          title: 'Plan commit 2',
          acceptanceCriteria: 'Plan: docs/plan_20261216_u | Kind: wp',
          initialState: BoardCardState.review,
        ))
            .value!;
        File(p.join(u2.workspaceRoot, 'u2.txt')).writeAsStringSync('u2\n');
        await coord2.syncCardAndCascade(u2.cardId);
        await coord2.transitionCard(
          cardId: u2.cardId,
          toState: BoardCardState.done,
          actorType: BoardActorType.human,
        );
        await coord2.waitForIdle(timeout: const Duration(seconds: 15));

        final unsafeRes = await coord2.squashPlanCommits(
          planDir: 'docs/plan_20261216_u',
          approvalGate: allowGate,
          sessionId: 'sess_unsafe',
        );
        expect(unsafeRes.ok, isFalse);
        expect(unsafeRes.error!.code, SyscallErrorCode.econflict);
        expect(unsafeRes.error!.reason, 'PLAN_SQUASH_UNSAFE_RANGE');
      },
      timeout: const Timeout(Duration(seconds: 90)),
    );
  });
}
