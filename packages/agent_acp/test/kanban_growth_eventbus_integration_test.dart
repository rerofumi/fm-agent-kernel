import 'dart:async';
import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kanban/agent_kanban.dart' as kanban;
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

class _CapturingRetroExecutor implements RetrospectiveJobExecutor {
  final List<BackgroundJobRecord> jobs = <BackgroundJobRecord>[];
  final List<Completer<void>> _waiters = <Completer<void>>[];

  Future<void> waitForCount(int count) async {
    while (jobs.length < count) {
      final c = Completer<void>();
      _waiters.add(c);
      await c.future.timeout(const Duration(seconds: 5));
    }
  }

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    jobs.add(job);
    final pending = List<Completer<void>>.from(_waiters);
    _waiters.clear();
    for (final c in pending) {
      if (!c.isCompleted) {
        c.complete();
      }
    }
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.noop,
      action: 'noop',
      noopReason: 'captured_for_test',
      workspaceCleanedUp: true,
    );
  }
}

void main() {
  group('KanbanSystemService <-> GrowthSystemService EventBus integration [REQ-02], [REQ-03]', () {
    test('card_done and card_rework propagate via SystemEventBus to update skill telemetry and enqueue growth jobs', () async {
      final botHome = initTempJjRepo(
        prefix: 'fm_kb_growth_bus_',
        initialFiles: <String, String>{
          'SOUL.md': '# Worker Bot\n',
          'profiles/reviewer/SOUL.md': '# Reviewer Bot\n',
          'skills/kb-skill/SKILL.md': SkillFrontmatterCodec.encode(
            name: 'kb-skill',
            description: 'Skill used during kanban cards.',
            bodyMarkdown: '# KB Skill\n',
            maturity: SkillMaturity.tentative,
            stats: const SkillTelemetryStats(
              activatedCount: 0,
              successCount: 0,
              reworkCount: 0,
            ),
          ),
        },
        initialCommit: true,
      );

      final sharedBus = SystemEventBus();
      final sharedEngine = BackgroundJobEngine();
      final retro = _CapturingRetroExecutor();
      final pair = InMemoryAcpStreamPair();
      final server = AcpServer(
        peer: JsonRpcPeer(input: pair.serverIn, output: pair.serverOut),
        config: AcpServerConfig(
          startupModel: 'local-ollama/test-model',
          defaultAgentHomeDir: botHome.path,
          eventBus: sharedBus,
          backgroundJobEngine: sharedEngine,
          enabledServiceIds: const <String>{'kanban', 'growth'},
          retrospectiveExecutor: retro,
          retrospectiveIdleDelay: const Duration(minutes: 5),
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await sharedEngine.dispose();
        await sharedBus.dispose();
        await pair.close();
      });

      final kanbanService = server.findService<kanban.KanbanSystemService>()!;
      final growthService = server.findService<GrowthSystemService>()!;
      expect(kanbanService, isNotNull);
      expect(growthService, isNotNull);

      final coordinator =
          await kanbanService.resolveAndRestoreBoardCoordinatorForScope(
        agentHomeDir: botHome.path,
        targetWorkspaceDir: botHome.path,
      );

      // --- Scenario 1: card_done (review -> done) ---
      final cardDone = await coordinator.ledger.createCard(
        title: 'Implement feature X',
        acceptanceCriteria: 'Tests pass',
        assigneePersonaId: 'default',
        reviewerPersonaId: 'reviewer',
        initialState: kanban.BoardCardState.review,
      );
      expect(cardDone.ok, isTrue);

      coordinator.recordCardTurnTrajectory(
        kanban.CardTurnTrajectoryRecord(
          cardId: cardDone.value!.cardId,
          personaId: 'default',
          isReviewSession: false,
          sessionId: 'card:${cardDone.value!.cardId}',
          turnIndex: 1,
          userInput: 'Implement feature X',
          finalResponse: 'Done implementing feature X.',
          succeeded: true,
          suspended: false,
          activatedSkills: const <ActivatedSkillRecord>[
            ActivatedSkillRecord(
              name: 'kb-skill',
              version: 1,
              sha256: 'abc123',
              maturity: SkillMaturity.tentative,
              scope: SkillScope.persona,
              activatedAtUtc: '2026-12-21T00:00:00.000Z',
            ),
          ],
          editedFiles: const <String>['lib/feature_x.dart'],
          jjDiffStat: 'lib/feature_x.dart | 10 ++++++++++',
        ),
      );

      final doneRes = await coordinator.transitionCard(
        cardId: cardDone.value!.cardId,
        toState: kanban.BoardCardState.done,
        actorType: kanban.BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Looks good!',
        refreshConflictsBeforeDone: false,
      );
      expect(doneRes.ok, isTrue);

      await retro.waitForCount(1);

      final skillFile = File(
        p.join(botHome.path, 'skills', 'kb-skill', 'SKILL.md'),
      );
      final afterDone = SkillFrontmatterCodec.parse(skillFile.readAsStringSync());
      expect(afterDone.ok, isTrue);
      expect(afterDone.document!.stats.activatedCount, equals(1));
      expect(afterDone.document!.stats.successCount, equals(1));
      expect(afterDone.document!.stats.reworkCount, equals(0));

      final job1 = retro.jobs[0];
      expect(job1.serviceId, equals('growth'));
      expect(job1.jobType, equals(GrowthJobTypes.retrospective));
      expect(job1.scopeKey, equals('persona:default'));
      expect(job1.payload['originSessionId'], equals('card:${cardDone.value!.cardId}'));
      expect(job1.payload['triggerReason'], equals('card_done'));

      // --- Scenario 2: card_rework (review -> todo/in_progress rework) ---
      final cardRework = await coordinator.ledger.createCard(
        title: 'Fix bug Y',
        acceptanceCriteria: 'Bug Y fixed',
        assigneePersonaId: 'default',
        reviewerPersonaId: 'reviewer',
        initialState: kanban.BoardCardState.review,
      );
      expect(cardRework.ok, isTrue);

      coordinator.recordCardTurnTrajectory(
        kanban.CardTurnTrajectoryRecord(
          cardId: cardRework.value!.cardId,
          personaId: 'default',
          isReviewSession: false,
          sessionId: 'card:${cardRework.value!.cardId}',
          turnIndex: 1,
          userInput: 'Fix bug Y',
          finalResponse: 'Attempted fix for Y.',
          succeeded: true,
          suspended: false,
          activatedSkills: const <ActivatedSkillRecord>[
            ActivatedSkillRecord(
              name: 'kb-skill',
              version: 1,
              sha256: 'abc123',
              maturity: SkillMaturity.tentative,
              scope: SkillScope.persona,
              activatedAtUtc: '2026-12-21T00:05:00.000Z',
            ),
          ],
          editedFiles: const <String>['lib/bug_y.dart'],
          jjDiffStat: 'lib/bug_y.dart | 4 ++--',
        ),
      );

      final reworkRes = await coordinator.transitionCard(
        cardId: cardRework.value!.cardId,
        toState: kanban.BoardCardState.inProgress,
        actorType: kanban.BoardActorType.bot,
        actorPersonaId: 'reviewer',
        comment: 'Missing edge-case test',
        refreshConflictsBeforeDone: false,
      );
      expect(reworkRes.ok, isTrue);

      await retro.waitForCount(2);

      final afterRework = SkillFrontmatterCodec.parse(skillFile.readAsStringSync());
      expect(afterRework.ok, isTrue);
      expect(afterRework.document!.stats.activatedCount, equals(2));
      expect(afterRework.document!.stats.successCount, equals(1));
      expect(afterRework.document!.stats.reworkCount, equals(1));

      final job2 = retro.jobs[1];
      expect(job2.serviceId, equals('growth'));
      expect(job2.jobType, equals(GrowthJobTypes.retrospective));
      expect(job2.scopeKey, equals('persona:default'));
      expect(job2.payload['originSessionId'], equals('card:${cardRework.value!.cardId}'));
      expect(job2.payload['triggerReason'], equals('card_rework'));
    });
  });
}
