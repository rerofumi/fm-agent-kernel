import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_kanban/agent_kanban.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:test/test.dart';

class _RecordingTransitionSubscriber implements BoardTransitionSubscriber {
  _RecordingTransitionSubscriber(
    this.label,
    this.log, {
    this.delayMs = 0,
  });

  final String label;
  final List<String> log;
  final int delayMs;

  @override
  Future<void> onTransitionCommitted(BoardTransitionContext context) async {
    log.add('start:$label:${context.outcome.card.cardId}');
    if (delayMs > 0) {
      await Future<void>.delayed(Duration(milliseconds: delayMs));
    }
    log.add('end:$label:${context.outcome.toState.wireValue}');
  }
}

BoardCard _sampleCard({
  String cardId = 'card_001',
  BoardCardState state = BoardCardState.ready,
  String? assigneePersonaId = 'coder',
  String? reviewerPersonaId,
  PendingInputPrompt? pendingInput,
}) {
  return BoardCard(
    cardId: cardId,
    title: 'Sample Card',
    description: 'desc',
    acceptanceCriteria: 'ac',
    targetWorkspaceDir: '/workspace',
    workspaceName: 'ws-card-$cardId',
    workspaceRoot: '/workspace/.agent_os/worktrees/ws-card-$cardId',
    baseChangeId: 'base123',
    workingChangeId: 'work123',
    commitId: 'commit123',
    state: state,
    assigneePersonaId: assigneePersonaId,
    reviewerPersonaId: reviewerPersonaId,
    pendingInput: pendingInput,
    createdAtUtc: '2026-12-16T00:00:00Z',
    updatedAtUtc: '2026-12-16T00:00:00Z',
  );
}

BoardDiscussionEntry _sampleDiscussionEntry({
  BoardCardState fromState = BoardCardState.backlog,
  BoardCardState toState = BoardCardState.ready,
}) {
  return BoardDiscussionEntry(
    timestampUtc: '2026-12-16T00:00:00Z',
    actorType: BoardActorType.human.wireValue,
    actorId: 'user',
    eventKind: 'transition',
    fromState: fromState.wireValue,
    toState: toState.wireValue,
    message: 'transition',
  );
}

ApprovalRequest _sampleApprovalRequest(String requestId) {
  return ApprovalRequest(
    requestId: requestId,
    sessionId: 'sess_1',
    pid: 1,
    syscallName: 'board_plan_squash',
    title: 'Squash plan commits',
    kind: 'edit',
    argsSummary: const <String, dynamic>{
      'planDir': 'docs/plan_demo',
      'commitCount': 2,
    },
  );
}

void main() {
  group('BoardTransitionPipeline ([D-1915])', () {
    test('executes registered BoardTransitionSubscribers sequentially in order',
        () async {
      final log = <String>[];
      final pipeline = BoardTransitionPipeline(<BoardTransitionSubscriber>[
        _RecordingTransitionSubscriber('first', log, delayMs: 15),
        _RecordingTransitionSubscriber('second', log),
      ]);
      pipeline.addSubscriber(_RecordingTransitionSubscriber('third', log));

      final card = _sampleCard(state: BoardCardState.ready);
      final outcome = BoardTransitionOutcome(
        card: card,
        fromState: BoardCardState.backlog,
        toState: BoardCardState.ready,
        discussionEntry: _sampleDiscussionEntry(),
      );

      await pipeline.dispatch(
        BoardTransitionContext(
          outcome: outcome,
          actorType: BoardActorType.human,
          actorPersonaId: 'user',
          comment: 'go',
        ),
      );

      expect(
        log,
        equals(<String>[
          'start:first:card_001',
          'end:first:ready',
          'start:second:card_001',
          'end:second:ready',
          'start:third:card_001',
          'end:third:ready',
        ]),
      );
      expect(pipeline.subscribers, hasLength(3));
    });

    test(
        'BoardCoordinator registers default 4 subscribers in order and preserves ChatNotificationBridge ledger wiring',
        () async {
      final tempDir = await Directory.systemTemp.createTemp('wp3b_coord_test_');
      addTearDown(() async {
        if (tempDir.existsSync()) {
          await tempDir.delete(recursive: true);
        }
      });

      final coordinator = BoardCoordinator(
        defaultTargetWorkspaceDir: tempDir.path,
        store: InMemoryBoardCardStore(
          targetWorkspaceDir: tempDir.path,
        ),
      );
      addTearDown(coordinator.dispose);

      expect(
        coordinator.transitionPipeline.subscribers
            .map((s) => s.runtimeType)
            .toList(),
        equals(<Type>[
          LearningTransitionSubscriber,
          CallbackTransitionSubscriber,
          MainlineIntegrationTransitionSubscriber,
          AutoDispatchTransitionSubscriber,
        ]),
      );
      expect(coordinator.ledger.onCardStateChanged, isNotNull);
    });

    test('AutoDispatchTransitionSubscriber triggers on ready, rework, and paused->in_progress',
        () async {
      final dispatched = <(String, String?)>[];
      var hasManager = true;
      final subscriber = AutoDispatchTransitionSubscriber(
        hasActorSessionManager: () => hasManager,
        enqueueAutoDispatch: (cardId, {reworkComment}) {
          dispatched.add((cardId, reworkComment));
        },
      );

      final readyCard = _sampleCard(cardId: 'c_ready', state: BoardCardState.ready);
      await subscriber.onTransitionCommitted(
        BoardTransitionContext(
          outcome: BoardTransitionOutcome(
            card: readyCard,
            fromState: BoardCardState.backlog,
            toState: BoardCardState.ready,
            discussionEntry: _sampleDiscussionEntry(),
          ),
          actorType: BoardActorType.human,
          actorPersonaId: null,
          comment: null,
        ),
      );

      final reworkCard =
          _sampleCard(cardId: 'c_rework', state: BoardCardState.inProgress);
      await subscriber.onTransitionCommitted(
        BoardTransitionContext(
          outcome: BoardTransitionOutcome(
            card: reworkCard,
            fromState: BoardCardState.review,
            toState: BoardCardState.inProgress,
            wasRework: true,
            discussionEntry: _sampleDiscussionEntry(
              fromState: BoardCardState.review,
              toState: BoardCardState.inProgress,
            ),
          ),
          actorType: BoardActorType.bot,
          actorPersonaId: 'reviewer',
          comment: 'Please fix edge case.',
        ),
      );

      final resumedCard =
          _sampleCard(cardId: 'c_resume', state: BoardCardState.inProgress);
      await subscriber.onTransitionCommitted(
        BoardTransitionContext(
          outcome: BoardTransitionOutcome(
            card: resumedCard,
            fromState: BoardCardState.paused,
            toState: BoardCardState.inProgress,
            discussionEntry: _sampleDiscussionEntry(
              fromState: BoardCardState.paused,
              toState: BoardCardState.inProgress,
            ),
          ),
          actorType: BoardActorType.human,
          actorPersonaId: null,
          comment: null,
        ),
      );

      hasManager = false;
      await subscriber.onTransitionCommitted(
        BoardTransitionContext(
          outcome: BoardTransitionOutcome(
            card: readyCard,
            fromState: BoardCardState.backlog,
            toState: BoardCardState.ready,
            discussionEntry: _sampleDiscussionEntry(),
          ),
          actorType: BoardActorType.human,
          actorPersonaId: null,
          comment: null,
        ),
      );

      expect(
        dispatched,
        equals(<(String, String?)>[
          ('c_ready', null),
          ('c_rework', 'Please fix edge case.'),
          ('c_resume', null),
        ]),
      );
    });

    test(
        'AutoDispatchTransitionSubscriber enqueues review on review transition even when assignee is null and respects active/queued/pendingInput guards ([D-2602])',
        () async {
      final implDispatched = <String>[];
      final reviewDispatched = <String>[];
      var hasManager = true;
      final activeReviewIds = <String>{};
      final queuedIds = <String>{};

      final subscriber = AutoDispatchTransitionSubscriber(
        hasActorSessionManager: () => hasManager,
        enqueueAutoDispatch: (cardId, {reworkComment}) {
          implDispatched.add(cardId);
        },
        enqueueReviewDispatch: reviewDispatched.add,
        isCardReviewActive: activeReviewIds.contains,
        isCardQueued: queuedIds.contains,
      );

      Future<void> dispatchReview(BoardCard card) {
        return subscriber.onTransitionCommitted(
          BoardTransitionContext(
            outcome: BoardTransitionOutcome(
              card: card,
              fromState: BoardCardState.inProgress,
              toState: BoardCardState.review,
              discussionEntry: _sampleDiscussionEntry(
                fromState: BoardCardState.inProgress,
                toState: BoardCardState.review,
              ),
            ),
            actorType: BoardActorType.human,
            actorPersonaId: null,
            comment: 'ready for review',
          ),
        );
      }

      // 1. assignee == null, reviewer set -> must enqueue review (not impl).
      await dispatchReview(
        _sampleCard(
          cardId: 'c_rev_no_assignee',
          state: BoardCardState.review,
          assigneePersonaId: null,
          reviewerPersonaId: 'reviewer',
        ),
      );

      // 2. reviewer missing/blank -> suppressed.
      await dispatchReview(
        _sampleCard(
          cardId: 'c_rev_no_reviewer',
          state: BoardCardState.review,
          assigneePersonaId: 'coder',
          reviewerPersonaId: '   ',
        ),
      );

      // 3. pendingInput != null -> suppressed.
      await dispatchReview(
        _sampleCard(
          cardId: 'c_rev_pending_input',
          state: BoardCardState.review,
          assigneePersonaId: 'coder',
          reviewerPersonaId: 'reviewer',
          pendingInput: PendingInputPrompt(
            question: 'Need clarification',
            requestedAtUtc: '2026-12-22T00:00:00Z',
          ),
        ),
      );

      // 4. already active review -> suppressed.
      activeReviewIds.add('c_rev_active');
      await dispatchReview(
        _sampleCard(
          cardId: 'c_rev_active',
          state: BoardCardState.review,
          assigneePersonaId: 'coder',
          reviewerPersonaId: 'reviewer',
        ),
      );

      // 5. already queued -> suppressed.
      queuedIds.add('c_rev_queued');
      await dispatchReview(
        _sampleCard(
          cardId: 'c_rev_queued',
          state: BoardCardState.review,
          assigneePersonaId: 'coder',
          reviewerPersonaId: 'reviewer',
        ),
      );

      // 6. actorSessionManager absent -> suppressed.
      hasManager = false;
      await dispatchReview(
        _sampleCard(
          cardId: 'c_rev_no_mgr',
          state: BoardCardState.review,
          assigneePersonaId: 'coder',
          reviewerPersonaId: 'reviewer',
        ),
      );

      expect(implDispatched, isEmpty);
      expect(reviewDispatched, equals(<String>['c_rev_no_assignee']));
    });
  });

  group('AuditedApprovalExecutor 5-path audit verification ([D-1915])', () {
    late InMemoryAuditLogSink sink;
    late AuditLogger auditLogger;
    late AuditedApprovalExecutor executor;

    setUp(() {
      sink = InMemoryAuditLogSink();
      auditLogger = AuditLogger(
        sessionId: 'sess_1',
        workspaceHostRoot: '/repo',
        sink: sink,
      );
      executor = AuditedApprovalExecutor(
        clock: () => DateTime.utc(2026, 12, 16, 12, 0, 0),
      );
    });

    List<Map<String, dynamic>> readAuditRecords() {
      return sink.syscallsLines
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList(growable: false);
    }

    test('Path 1: missing ApprovalGate logs deniedByPolicy and fails with APPROVAL_GATE_REQUIRED',
        () async {
      var executed = false;
      final res = await executor.execute<String>(
        syscallName: 'board_plan_squash',
        sessionId: 'sess_1',
        pid: 1,
        argsSummary: const <String, dynamic>{'planDir': 'docs/plan_demo'},
        approvalGate: null,
        auditLogger: auditLogger,
        targetWorkspaceDir: '/repo',
        buildApprovalRequest: () => _sampleApprovalRequest('req_1'),
        revalidateAfterApproval: () async => null,
        executeApproved: (_) async {
          executed = true;
          return const SyscallResult<AuditedExecutionOutcome<String>>.success(
            AuditedExecutionOutcome<String>(value: 'ok'),
          );
        },
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.eperm);
      expect(res.error!.reason, 'APPROVAL_GATE_REQUIRED');
      expect(executed, isFalse);

      final records = readAuditRecords();
      expect(records, hasLength(1));
      expect(records.single['decision'], AuditDecision.deniedByPolicy.wireValue);
      expect(records.single['ok'], isFalse);
      expect(records.single['errorCode'], 'EPERM');
      expect(records.single['errorReason'], 'APPROVAL_GATE_REQUIRED');
      expect(records.single['durationMs'], 0);
    });

    test('Path 2a: user denial logs deniedByUser with cancelled=false',
        () async {
      var executed = false;
      final gate = ApprovalGate(
        handler: PolicyApprovalHandler.alwaysReject(),
      );

      final res = await executor.execute<String>(
        syscallName: 'board_plan_squash',
        sessionId: 'sess_1',
        pid: 1,
        argsSummary: const <String, dynamic>{'planDir': 'docs/plan_demo'},
        approvalGate: gate,
        auditLogger: auditLogger,
        buildApprovalRequest: () => _sampleApprovalRequest('req_2a'),
        revalidateAfterApproval: () async => null,
        executeApproved: (_) async {
          executed = true;
          return const SyscallResult<AuditedExecutionOutcome<String>>.success(
            AuditedExecutionOutcome<String>(value: 'ok'),
          );
        },
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.eperm);
      expect(res.error!.reason, 'APPROVAL_DENIED');
      expect(executed, isFalse);

      final records = readAuditRecords();
      expect(records, hasLength(1));
      expect(records.single['decision'], AuditDecision.deniedByUser.wireValue);
      expect(records.single['ok'], isFalse);
      expect(records.single['errorReason'], 'APPROVAL_DENIED');
      expect(
        (records.single['resultSummary'] as Map<String, dynamic>)['cancelled'],
        isFalse,
      );
    });

    test(
        'Path 2b: cancellation while awaiting ApprovalGate logs deniedByUser with cancelled=true',
        () async {
      final started = Completer<void>();
      final neverResolves = Completer<ApprovalDecision>();
      final cancelSource = CancellationTokenSource();
      var executed = false;

      final gate = ApprovalGate(
        handler: PolicyApprovalHandler((_, _) {
          if (!started.isCompleted) {
            started.complete();
          }
          return neverResolves.future;
        }),
      );

      final future = executor.execute<String>(
        syscallName: 'board_plan_squash',
        sessionId: 'sess_1',
        pid: 1,
        argsSummary: const <String, dynamic>{'planDir': 'docs/plan_demo'},
        approvalGate: gate,
        auditLogger: auditLogger,
        cancelToken: cancelSource.token,
        cancelledMessage: 'Plan squash approval was cancelled.',
        buildApprovalRequest: () => _sampleApprovalRequest('req_2b'),
        revalidateAfterApproval: () async => null,
        executeApproved: (_) async {
          executed = true;
          return const SyscallResult<AuditedExecutionOutcome<String>>.success(
            AuditedExecutionOutcome<String>(value: 'ok'),
          );
        },
      );

      await started.future;
      cancelSource.cancel('user_cancelled');
      final res = await future;

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.eperm);
      expect(res.error!.reason, 'APPROVAL_DENIED');
      expect(res.error!.message, 'Plan squash approval was cancelled.');
      expect(executed, isFalse);

      final records = readAuditRecords();
      expect(records, hasLength(1));
      expect(records.single['decision'], AuditDecision.deniedByUser.wireValue);
      expect(records.single['ok'], isFalse);
      expect(
        (records.single['resultSummary'] as Map<String, dynamic>)['cancelled'],
        isTrue,
      );
    });

    test(
        'Path 3: post-approval stale state fails with ECONFLICT PLAN_SQUASH_STALE_STATE and logs approvedByUser + ok=false',
        () async {
      var executed = false;
      final gate = ApprovalGate(
        handler: PolicyApprovalHandler.alwaysAllow(),
      );

      final res = await executor.execute<String>(
        syscallName: 'board_plan_squash',
        sessionId: 'sess_1',
        pid: 1,
        argsSummary: const <String, dynamic>{'planDir': 'docs/plan_demo'},
        approvalGate: gate,
        auditLogger: auditLogger,
        buildApprovalRequest: () => _sampleApprovalRequest('req_3'),
        revalidateAfterApproval: () async => const SyscallError(
          code: SyscallErrorCode.econflict,
          reason: 'PLAN_SQUASH_STALE_STATE',
          message: 'Plan cards changed while awaiting approval.',
          recoverable: true,
        ),
        executeApproved: (_) async {
          executed = true;
          return const SyscallResult<AuditedExecutionOutcome<String>>.success(
            AuditedExecutionOutcome<String>(value: 'ok'),
          );
        },
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.econflict);
      expect(res.error!.reason, 'PLAN_SQUASH_STALE_STATE');
      expect(executed, isFalse);

      final records = readAuditRecords();
      expect(records, hasLength(1));
      expect(records.single['decision'], AuditDecision.approvedByUser.wireValue);
      expect(records.single['ok'], isFalse);
      expect(records.single['errorCode'], 'ECONFLICT');
      expect(records.single['errorReason'], 'PLAN_SQUASH_STALE_STATE');
    });

    test('Path 4: approved execution failure logs approvedByUser + ok=false',
        () async {
      final gate = ApprovalGate(
        handler: PolicyApprovalHandler.alwaysAllow(),
      );

      final res = await executor.execute<String>(
        syscallName: 'board_plan_squash',
        sessionId: 'sess_1',
        pid: 1,
        argsSummary: const <String, dynamic>{'planDir': 'docs/plan_demo'},
        approvalGate: gate,
        auditLogger: auditLogger,
        buildApprovalRequest: () => _sampleApprovalRequest('req_4'),
        revalidateAfterApproval: () async => null,
        executeApproved: (_) async => const SyscallResult<
            AuditedExecutionOutcome<String>>.failure(
          SyscallError(
            code: SyscallErrorCode.eio,
            reason: 'PLAN_SQUASH_FAILED',
            message: 'jj squash failed',
            recoverable: true,
          ),
        ),
      );

      expect(res.ok, isFalse);
      expect(res.error!.code, SyscallErrorCode.eio);
      expect(res.error!.reason, 'PLAN_SQUASH_FAILED');

      final records = readAuditRecords();
      expect(records, hasLength(1));
      expect(records.single['decision'], AuditDecision.approvedByUser.wireValue);
      expect(records.single['ok'], isFalse);
      expect(records.single['errorCode'], 'EIO');
      expect(records.single['errorReason'], 'PLAN_SQUASH_FAILED');
      expect(
        (records.single['resultSummary']
            as Map<String, dynamic>)['approvalOption'],
        ApprovalOption.allowOnce.wireValue,
      );
    });

    test(
        'Path 5: approved execution success logs approvedByUser + ok=true with jjChangeId/jjOpId and merged resultSummary',
        () async {
      final gate = ApprovalGate(
        handler: PolicyApprovalHandler.alwaysAllow(),
      );

      final res = await executor.execute<String>(
        syscallName: 'board_plan_squash',
        sessionId: 'sess_1',
        pid: 1,
        argsSummary: const <String, dynamic>{'planDir': 'docs/plan_demo'},
        approvalGate: gate,
        auditLogger: auditLogger,
        targetWorkspaceDir: '/repo',
        buildApprovalRequest: () => _sampleApprovalRequest('req_5'),
        revalidateAfterApproval: () async => null,
        executeApproved: (_) async =>
            const SyscallResult<AuditedExecutionOutcome<String>>.success(
          AuditedExecutionOutcome<String>(
            value: 'squashed_ok',
            jjChangeId: 'chg_sq_1',
            jjOpId: 'op_sq_1',
            resultSummary: <String, dynamic>{
              'squashedChangeId': 'chg_sq_1',
              'squashedCardIds': <String>['c1', 'c2'],
            },
          ),
        ),
      );

      expect(res.ok, isTrue);
      expect(res.value, 'squashed_ok');

      final records = readAuditRecords();
      expect(records, hasLength(1));
      expect(records.single['decision'], AuditDecision.approvedByUser.wireValue);
      expect(records.single['ok'], isTrue);
      expect(records.single['jjChangeId'], 'chg_sq_1');
      expect(records.single['jjOpId'], 'op_sq_1');
      final summary = records.single['resultSummary'] as Map<String, dynamic>;
      expect(summary['approvalOption'], ApprovalOption.allowOnce.wireValue);
      expect(summary['squashedChangeId'], 'chg_sq_1');
      expect(summary['squashedCardIds'], equals(<String>['c1', 'c2']));
    });
  });

  group('ServiceManifest command exposure ([D-2214])', () {
    test('KanbanSystemService.manifest exposes 6 direct kanban_* and 1 discoverable board_reorder',
        () {
      final service = KanbanSystemService();
      final manifest = service.manifest;
      expect(manifest.serviceId, equals('kanban'));
      expect(manifest.version, equals('1.0.0'));
      expect(manifest.commands, hasLength(7));

      final directNames = manifest.commands
          .where((c) => c.exposureTier == ServiceExposureTier.direct)
          .map((c) => c.directToolNameFor(manifest.serviceId)!)
          .toSet();
      expect(
        directNames,
        equals(<String>{
          'kanban_board_get',
          'kanban_board_list',
          'kanban_board_transition',
          'kanban_board_update',
          'kanban_dispatch_card',
          'kanban_task_stack',
        }),
      );

      final discoverableNames = manifest.commands
          .where((c) => c.exposureTier == ServiceExposureTier.discoverable)
          .map((c) => c.name)
          .toSet();
      expect(discoverableNames, equals(<String>{'board_reorder'}));

      expect(
        manifest.commands.map((c) => c.name).toSet(),
        equals(kanbanCommandNames),
      );
    });
  });
}
