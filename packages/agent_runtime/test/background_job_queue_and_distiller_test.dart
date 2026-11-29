import 'dart:async';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void _initJjRepo(String dirPath) {
  Directory(dirPath).createSync(recursive: true);
  final res = Process.runSync(
    'jj',
    const <String>['git', 'init', '--colocate'],
    workingDirectory: dirPath,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError('jj git init failed in $dirPath: ${res.stderr}');
  }
}

void _jjCommit(String dirPath, String message) {
  final desc = Process.runSync(
    'jj',
    <String>['--no-pager', 'describe', '-m', message],
    workingDirectory: dirPath,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (desc.exitCode != 0) {
    throw StateError('jj describe failed: ${desc.stderr}');
  }
  final next = Process.runSync(
    'jj',
    const <String>['--no-pager', 'new', '-m', 'working'],
    workingDirectory: dirPath,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (next.exitCode != 0) {
    throw StateError('jj new failed: ${next.stderr}');
  }
}

class _FakeRetroExecutor implements RetrospectiveJobExecutor {
  _FakeRetroExecutor({
    this.onRun,
  });

  final Future<RetrospectiveRunResult> Function(
    BackgroundJobRecord job,
    CancellationToken? cancelToken,
  )? onRun;
  final List<BackgroundJobRecord> executedJobs = <BackgroundJobRecord>[];

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    executedJobs.add(job);
    if (onRun != null) {
      return onRun!(job, cancelToken);
    }
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.completed,
      action: 'create',
      mutatedSkills: const <String>['learned-skill'],
      integratedChangeId: 'abcdef123456',
    );
  }
}

class _SimpleLlmDriver implements LlmDriver {
  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    yield LlmDoneEvent(
      LlmChatResponse(
        content: 'Done.',
        usage: const LlmUsageTelemetry(
          promptTokens: 10,
          completionTokens: 4,
          durationMs: 1,
        ),
        finishReason: 'stop',
      ),
    );
  }
}

void main() {
  group('BackgroundJobScheduler & TrajectoryDistiller ([D-808], [D-809], REQ-06)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp5_bg_distill_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
      'TrajectoryDistiller deterministically extracts goal, skills, [Suspect Tentative Skill], '
      'friction events (<=16), jj diff stat, enforces <=3200 tokens, and redacts secrets',
      () {
        final redactor = SecretRedactor()
          ..registerSecret('super_secret_token_99999');

        final frictions = List<TrajectoryFrictionEvent>.generate(
          22,
          (i) => TrajectoryFrictionEvent(
            kind: i.isEven ? 'syscall_error' : 'exec_nonzero',
            syscallName: i.isEven ? 'sys_edit_block' : 'sys_exec',
            errorCode: i.isEven ? 'ECONFLICT' : 'EXIT_1',
            errorReason: i.isEven ? 'HASH_MISMATCH' : null,
            argsSummary: 'key=sk-testSecretKey1234567890abcd',
            detail:
                'Error #$i with secret super_secret_token_99999 ${'x' * 500}',
          ),
        );

        const distiller = TrajectoryDistiller();
        final distilled = distiller.distill(
          TrajectoryDistillInput(
            initialUserPrompt:
                'Fix auth using key sk-projTestSecretKey1234567890abcdef and super_secret_token_99999',
            finalResponseSummary:
                'Patched auth safely without leaking super_secret_token_99999',
            outcome: 'rolled_back',
            activatedSkills: const <ActivatedSkillRecord>[
              ActivatedSkillRecord(
                name: 'jwt-helper',
                version: 2,
                sha256: 'abc123',
                maturity: SkillMaturity.tentative,
                scope: SkillScope.persona,
                activatedAtUtc: '2026-11-29T00:00:00Z',
              ),
            ],
            suspectTentativeSkills: const <String>['jwt-helper'],
            frictionEvents: frictions,
            editedFiles: const <String>['/workspace/lib/auth.dart'],
            jjDiffStat:
                'lib/auth.dart | 12 +++++++-----\n# secret super_secret_token_99999\n${'a' * 2000}',
          ),
          redactor: redactor,
        );

        expect(distilled.outcome, 'rolled_back');
        expect(distilled.frictionEvents.length, 16);
        expect(distilled.estimatedTokens, lessThanOrEqualTo(3200));

        final rendered = distilled.renderPromptMarkdown();
        expect(rendered.startsWith('[Suspect Tentative Skill: jwt-helper]'), isTrue);
        expect(rendered, isNot(contains('super_secret_token_99999')));
        expect(rendered, isNot(contains('sk-projTestSecretKey1234567890abcdef')));
        expect(rendered, isNot(contains('sk-testSecretKey1234567890abcd')));
        expect(rendered, contains('jwt-helper'));
        expect(rendered, contains('/workspace/lib/auth.dart'));
      },
    );

    test(
      'background job completes independently after parent LeadAgent.runTurn ends (PARENT_TURN_ENDED)',
      () async {
        final botHome = p.join(tempRoot.path, 'bot_independent');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul\nHelper.');
        _jjCommit(botHome, '[genesis:default] init');

        final jobStarted = Completer<void>();
        final allowJobFinish = Completer<void>();
        final executor = _FakeRetroExecutor(
          onRun: (job, cancelToken) async {
            if (!jobStarted.isCompleted) {
              jobStarted.complete();
            }
            await allowJobFinish.future;
            return RetrospectiveRunResult(
              status: BackgroundJobStatus.completed,
              action: 'create',
              mutatedSkills: const <String>['post-turn-skill'],
              integratedChangeId: 'chg_indep_001',
            );
          },
        );

        final scheduler = BackgroundJobScheduler(
          repoLockRegistry: JjRepositoryLockRegistry(),
          providerQueue: ProviderExecutionQueue(),
          executor: executor,
          retrospectiveIdleDelay: const Duration(milliseconds: 20),
        );

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: botHome,
            agentHomeDir: botHome,
            enableStage2Multiprocess: true,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: _SimpleLlmDriver(),
            },
          ),
        );

        final turnResult = await bootstrap.leadAgent.runTurn(
          userInput: 'Implement feature X',
        );
        expect(turnResult.ok, isTrue);

        // Notify scheduler after parent turn ends (PARENT_TURN_ENDED cleanup already ran).
        await scheduler.onTurnCompleted(
          agentHomeDir: botHome,
          personaId: 'default',
          sessionId: bootstrap.sessionId,
          turnIndex: turnResult.turnIndex,
          userInput: 'Implement feature X',
          finalResponse: turnResult.finalText,
          succeeded: true,
          suspended: false,
          toolCallsExecuted: 3,
          mutatingOrExecCount: 2,
        );

        // Dispose parent session completely while background job is still running!
        await bootstrap.dispose();
        await jobStarted.future.timeout(const Duration(seconds: 5));

        allowJobFinish.complete();
        await scheduler.waitForAllInFlight();

        final store = BackgroundJobStore(agentHomeDir: botHome);
        final jobs = await store.listAll();
        expect(jobs, hasLength(1));
        expect(jobs.single.status, BackgroundJobStatus.completed);
        expect(jobs.single.result.mutatedSkills, contains('post-turn-skill'));

        await scheduler.dispose();
      },
    );

    test(
      'trigger granularity: Mode A never fires, chitchat updates telemetry only (0 LLM jobs), '
      'substantive task fires after idle delay, /rollback fires immediately with suspect tentative skill',
      () async {
        final botHome = p.join(tempRoot.path, 'bot_granularity');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
        final skillDir = Directory(p.join(botHome, 'skills', 'trial-skill'))
          ..createSync(recursive: true);
        File(p.join(skillDir.path, 'SKILL.md')).writeAsStringSync(
          SkillFrontmatterCodec.encode(
            name: 'trial-skill',
            description: 'A tentative trial skill',
            bodyMarkdown: '# Trial\nBody.',
            maturity: SkillMaturity.tentative,
            version: 1,
            stats: const SkillTelemetryStats(
              activatedCount: 0,
              successCount: 0,
              reworkCount: 0,
            ),
          ),
        );
        _jjCommit(botHome, 'init with trial-skill');

        final executor = _FakeRetroExecutor();
        final scheduler = BackgroundJobScheduler(
          repoLockRegistry: JjRepositoryLockRegistry(),
          providerQueue: ProviderExecutionQueue(),
          executor: executor,
          retrospectiveIdleDelay: const Duration(milliseconds: 40),
        );

        // 1. Mode A (agentHomeDir == null) -> zero jobs.
        await scheduler.onTurnCompleted(
          agentHomeDir: null,
          personaId: 'default',
          sessionId: 'sess_mode_a',
          turnIndex: 1,
          userInput: 'Edit code',
          finalResponse: 'Edited',
          succeeded: true,
          suspended: false,
          toolCallsExecuted: 5,
          mutatingOrExecCount: 3,
        );
        await Future<void>.delayed(const Duration(milliseconds: 60));
        expect(executor.executedJobs, isEmpty);

        // 2. Mode B chitchat (toolCallsExecuted <= 1, 0 mutating, 0 friction) -> 0 LLM jobs, telemetry updated!
        final activated = const ActivatedSkillRecord(
          name: 'trial-skill',
          version: 1,
          sha256: 'abc',
          maturity: SkillMaturity.tentative,
          scope: SkillScope.persona,
          activatedAtUtc: '2026-11-29T00:00:00Z',
        );
        final telemetry = await scheduler.onTurnCompleted(
          agentHomeDir: botHome,
          personaId: 'default',
          sessionId: 'sess_chat',
          turnIndex: 1,
          userInput: 'Hello!',
          finalResponse: 'Hi there!',
          succeeded: true,
          suspended: false,
          toolCallsExecuted: 1,
          mutatingOrExecCount: 0,
          activatedSkills: <ActivatedSkillRecord>[activated],
        );
        expect(telemetry?.updatedSkills, contains('trial-skill'));
        await Future<void>.delayed(const Duration(milliseconds: 70));
        expect(executor.executedJobs, isEmpty);

        // Verify stats updated on disk without LLM job.
        final parsedAfterChat = SkillFrontmatterCodec.parse(
          File(p.join(skillDir.path, 'SKILL.md')).readAsStringSync(),
        );
        expect(parsedAfterChat.document!.stats.activatedCount, 1);
        expect(parsedAfterChat.document!.stats.successCount, 1);

        // 3. Substantive task -> fires after idle delay.
        await scheduler.onTurnCompleted(
          agentHomeDir: botHome,
          personaId: 'default',
          sessionId: 'sess_task',
          turnIndex: 1,
          userInput: 'Refactor module',
          finalResponse: 'Refactored',
          succeeded: true,
          suspended: false,
          toolCallsExecuted: 4,
          mutatingOrExecCount: 2,
        );
        await Future<void>.delayed(const Duration(milliseconds: 90));
        await scheduler.waitForAllInFlight();
        expect(executor.executedJobs, hasLength(1));
        expect(executor.executedJobs.first.triggerReason, 'idle_after_task');

        // 4. /rollback -> immediate zero-delay fire + rework_count += 1 + suspectTentativeSkills.
        final rollbackJob = await scheduler.onRollbackTriggered(
          agentHomeDir: botHome,
          personaId: 'default',
          sessionId: 'sess_chat',
          rollbackReason: 'Broke tests',
        );
        expect(rollbackJob, isNotNull);
        expect(rollbackJob!.triggerReason, 'rollback');
        await scheduler.waitForAllInFlight();
        expect(executor.executedJobs, hasLength(2));

        final traj = DistilledTrajectory.fromJson(
          executor.executedJobs.last.trajectory,
        );
        expect(traj.suspectTentativeSkills, contains('trial-skill'));
        expect(
          traj.renderPromptMarkdown(),
          contains('[Suspect Tentative Skill: trial-skill]'),
        );

        final parsedAfterRollback = SkillFrontmatterCodec.parse(
          File(p.join(skillDir.path, 'SKILL.md')).readAsStringSync(),
        );
        expect(parsedAfterRollback.document!.stats.reworkCount, 1);
        expect(parsedAfterRollback.document!.stats.successCount, 0);

        await scheduler.dispose();
      },
    );

    test(
      'startup recovery: prevents double-integration for already-committed running job, '
      'cleans stale ws-retro-*, re-queues unintegrated running job, and dispose() reverts running job to pending (TA-03)',
      () async {
        final botHome = p.join(tempRoot.path, 'bot_recovery');
        _initJjRepo(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
        _jjCommit(botHome, '[genesis:default] init');

        // Create a real growth commit in jj history for job_already_done.
        File(p.join(botHome, 'note.txt')).writeAsStringSync('done');
        _jjCommit(
          botHome,
          '[growth:default] create: already-done (origin: s1, job: job_already_done)',
        );

        // Leave stale ws-retro directory for both jobs.
        final staleDoneDir = Directory(
          JjWorkspaceOps.retroWorkspaceRoot(botHome, 'job_already_done'),
        )..createSync(recursive: true);
        final staleRetryDir = Directory(
          JjWorkspaceOps.retroWorkspaceRoot(botHome, 'job_needs_retry'),
        )..createSync(recursive: true);

        final store = BackgroundJobStore(agentHomeDir: botHome);
        await store.save(
          BackgroundJobRecord(
            jobId: 'job_already_done',
            kind: BackgroundJobKind.retrospective,
            status: BackgroundJobStatus.running,
            agentHomeDir: botHome,
            personaId: 'default',
            originSessionId: 's1',
            triggerReason: 'idle_after_task',
            createdAtUtc: '2026-11-29T01:00:00Z',
            updatedAtUtc: '2026-11-29T01:00:00Z',
          ),
        );
        await store.save(
          BackgroundJobRecord(
            jobId: 'job_needs_retry',
            kind: BackgroundJobKind.retrospective,
            status: BackgroundJobStatus.running,
            agentHomeDir: botHome,
            personaId: 'default',
            originSessionId: 's2',
            triggerReason: 'idle_after_task',
            createdAtUtc: '2026-11-29T01:01:00Z',
            updatedAtUtc: '2026-11-29T01:01:00Z',
          ),
        );

        final executor = _FakeRetroExecutor();
        final scheduler = BackgroundJobScheduler(
          repoLockRegistry: JjRepositoryLockRegistry(),
          providerQueue: ProviderExecutionQueue(),
          executor: executor,
        );

        await scheduler.recoverJobsForAgentHome(botHome);
        await scheduler.waitForAllInFlight();

        // job_already_done was NOT re-executed (no double integration!), stale dir cleaned.
        expect(
          executor.executedJobs.map((j) => j.jobId),
          equals(<String>['job_needs_retry']),
        );
        expect(staleDoneDir.existsSync(), isFalse);
        expect(staleRetryDir.existsSync(), isFalse);

        final loadedDone = await store.load('job_already_done');
        expect(loadedDone.ok, isTrue, reason: loadedDone.error?.toString());
        expect(loadedDone.value!.status, BackgroundJobStatus.completed);
        expect(loadedDone.value!.result.integratedChangeId, isNotNull);

        final loadedRetry = await store.load('job_needs_retry');
        expect(loadedRetry.value!.status, BackgroundJobStatus.completed);
        expect(loadedRetry.value!.recoveryAttempts, 1);

        await scheduler.dispose();

        // Test dispose() clean interruption -> reverts running job atomically to pending (TA-03).
        final runningEntered = Completer<void>();
        final slowExecutor = _FakeRetroExecutor(
          onRun: (job, cancelToken) async {
            if (!runningEntered.isCompleted) {
              runningEntered.complete();
            }
            await cancelToken!.onCancel;
            return RetrospectiveRunResult(
              status: BackgroundJobStatus.cancelled,
              workspaceCleanedUp: true,
            );
          },
        );
        final scheduler2 = BackgroundJobScheduler(
          repoLockRegistry: JjRepositoryLockRegistry(),
          providerQueue: ProviderExecutionQueue(),
          executor: slowExecutor,
        );

        final disposeJob = BackgroundJobRecord(
          jobId: 'job_dispose_interrupt',
          kind: BackgroundJobKind.retrospective,
          status: BackgroundJobStatus.pending,
          agentHomeDir: botHome,
          personaId: 'default',
          originSessionId: 's3',
          triggerReason: 'manual_reflect',
          createdAtUtc: '2026-11-29T02:00:00Z',
          updatedAtUtc: '2026-11-29T02:00:00Z',
        );
        unawaited(scheduler2.enqueueJob(disposeJob));
        await runningEntered.future.timeout(const Duration(seconds: 5));

        await scheduler2.dispose();

        final loadedInterrupted = await store.load('job_dispose_interrupt');
        expect(loadedInterrupted.ok, isTrue);
        expect(loadedInterrupted.value!.status, BackgroundJobStatus.pending);
      },
    );
  });
}
