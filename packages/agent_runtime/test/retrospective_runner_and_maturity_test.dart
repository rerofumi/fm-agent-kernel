import 'dart:async';
import 'dart:convert';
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

LlmDoneEvent _done({
  String content = '',
  List<LlmToolCallSpec> toolCalls = const <LlmToolCallSpec>[],
}) {
  return LlmDoneEvent(
    LlmChatResponse(
      content: content,
      toolCalls: toolCalls,
      usage: const LlmUsageTelemetry(
        promptTokens: 12,
        completionTokens: 6,
        durationMs: 1,
      ),
      finishReason: toolCalls.isEmpty ? 'stop' : 'tool_calls',
    ),
  );
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._handlers);

  final List<Future<List<LlmStreamEvent>> Function(LlmChatRequest request)>
      _handlers;
  final List<LlmChatRequest> recordedRequests = <LlmChatRequest>[];
  int _callIndex = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    recordedRequests.add(request);
    final idx =
        _callIndex < _handlers.length ? _callIndex : _handlers.length - 1;
    _callIndex += 1;
    final events = await _handlers[idx](request);
    for (final event in events) {
      yield event;
    }
  }
}

class _ConcurrencyTrackingExecutor implements RetrospectiveJobExecutor {
  _ConcurrencyTrackingExecutor({required this.delay});

  final Duration delay;
  final Map<String, int> activeByPersona = <String, int>{};
  final Map<String, int> maxConcurrentByPersona = <String, int>{};
  final List<String> completionOrder = <String>[];

  @override
  Future<RetrospectiveRunResult> runJob(
    BackgroundJobRecord job, {
    CancellationToken? cancelToken,
  }) async {
    final active = (activeByPersona[job.personaId] ?? 0) + 1;
    activeByPersona[job.personaId] = active;
    final prevMax = maxConcurrentByPersona[job.personaId] ?? 0;
    if (active > prevMax) {
      maxConcurrentByPersona[job.personaId] = active;
    }

    await Future<void>.delayed(delay);

    activeByPersona[job.personaId] = (activeByPersona[job.personaId] ?? 1) - 1;
    completionOrder.add(job.jobId);
    return RetrospectiveRunResult(
      status: BackgroundJobStatus.completed,
      action: 'noop',
      noopReason: 'tracked',
    );
  }
}

void main() {
  group(
    'RetrospectiveRunner, Maturity Promotion, Persona Serialization & Conflict Guard ([D-811], [D-814], REQ-02, REQ-07, REQ-08, REQ-10)',
    () {
      late Directory tempRoot;

      setUp(() {
        tempRoot = Directory.systemTemp.createTempSync('fm_wp5_retro_');
      });

      tearDown(() {
        if (tempRoot.existsSync()) {
          tempRoot.deleteSync(recursive: true);
        }
      });

      test(
        'RetrospectiveRunner isolates ws-retro-<jobId>, enforces Retrospective ACL, creates skill via sys_skill_create, '
        'integrates [growth:default] onto mainline, cleans ws-retro, overlays live active session (TA-06), and updates next Run catalog',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_grow');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Default Soul');
          File(p.join(botHome, 'AGENTS.md')).writeAsStringSync('# Default Role');
          File(p.join(botHome, 'MEMORY.md')).writeAsStringSync('# Memory');
          // Add another persona whose directory must be denied by Retrospective ACL ([D-804]).
          final otherDir = Directory(p.join(botHome, 'profiles', 'secret_bot'))
            ..createSync(recursive: true);
          File(p.join(otherDir.path, 'MEMORY.md'))
              .writeAsStringSync('TOP_SECRET_OTHER_PERSONA_MEMORY');
          _jjCommit(botHome, '[genesis:default] Initialize bot');

          final repoLocks = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          final growthEvents = <GrowthEvent>[];

          // Active session BEFORE growth (initial skills == 0; TA-06 keeps sys_skill_read registered!).
          final activeBootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              repoLockRegistry: repoLocks,
              providerExecutionQueue: providerQueue,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: _ScriptedLlmDriver(
                  <Future<List<LlmStreamEvent>> Function(LlmChatRequest)>[
                    (_) async => <LlmStreamEvent>[_done(content: 'ok')],
                  ],
                ),
              },
            ),
          );
          expect(activeBootstrap.skillRegistry.isEmpty, isTrue);

          // Retrospective LLM script:
          // Step 1: try reading other persona's MEMORY.md (MUST fail EACCES: PROTECTED_PERSONA_PATH)
          //         AND try sys_write_file (MUST fail EPERM/EACCES)
          // Step 2: call sys_skill_create("jj-pointer-check")
          // Step 3: finish
          final retroDriver = _ScriptedLlmDriver(
            <Future<List<LlmStreamEvent>> Function(LlmChatRequest)>[
              (_) async {
                final c1 = LlmToolCallSpec(
                  id: 'acl_read_other',
                  name: 'sys_read_lines',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/profiles/secret_bot/MEMORY.md',
                    'startLine': 1,
                    'endLine': 10,
                  },
                );
                final c2 = LlmToolCallSpec(
                  id: 'acl_direct_write',
                  name: 'sys_write_file',
                  arguments: const <String, dynamic>{
                    'path': '/workspace/SOUL.md',
                    'content': 'hacked',
                  },
                );
                return <LlmStreamEvent>[
                  LlmToolCallEvent(c1),
                  LlmToolCallEvent(c2),
                  _done(toolCalls: <LlmToolCallSpec>[c1, c2]),
                ];
              },
              (req) async {
                // Verify both unauthorized calls were rejected in tool results!
                final allText = req.prompt.messages
                    .map((ProjectedMessage m) => m.content)
                    .join('\n');
                expect(allText, contains('PROTECTED_PERSONA_PATH'));
                expect(allText, isNot(contains('TOP_SECRET_OTHER_PERSONA_MEMORY')));

                final createCall = LlmToolCallSpec(
                  id: 'grow_create_1',
                  name: 'sys_skill_create',
                  arguments: const <String, dynamic>{
                    'name': 'jj-pointer-check',
                    'description':
                        'Verify relative .jj/repo pointers before workspace operations.',
                    'bodyMarkdown':
                        '# JJ Pointer Check\nAlways resolve relative `.jj/repo` files from `<ws>/.jj`.',
                    'requiredCapabilities': <String>['read'],
                  },
                );
                return <LlmStreamEvent>[
                  LlmToolCallEvent(createCall),
                  _done(toolCalls: <LlmToolCallSpec>[createCall]),
                ];
              },
              (_) async => <LlmStreamEvent>[
                _done(content: 'Created tentative skill jj-pointer-check.'),
              ],
            ],
          );

          final runner = RetrospectiveRunner(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: retroDriver,
            },
          );
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: runner,
            onGrowthEvent: growthEvents.add,
            onSkillsLearned: (home, persona, skills, {growthNotice}) {
              for (final s in skills) {
                activeBootstrap.applyLiveLearnedSkill(s);
              }
            },
          );

          final completedJob = await scheduler.triggerReflectNow(
            agentHomeDir: botHome,
            personaId: 'default',
            originSessionId: activeBootstrap.sessionId,
            wait: true,
          );

          expect(
            completedJob.status,
            BackgroundJobStatus.completed,
            reason: completedJob.result.errorMessage,
          );
          expect(completedJob.result.mutatedSkills, contains('jj-pointer-check'));
          expect(completedJob.result.integratedChangeId, isNotNull);

          // 1. Verify ws-retro-<jobId> directory is 100% cleaned up!
          final wsRetroDir = Directory(
            JjWorkspaceOps.retroWorkspaceRoot(botHome, completedJob.jobId),
          );
          expect(wsRetroDir.existsSync(), isFalse);

          // 2. Verify mainline has SKILL.md and [growth:default] commit!
          final skillFile = File(
            p.join(botHome, 'skills', 'jj-pointer-check', 'SKILL.md'),
          );
          expect(skillFile.existsSync(), isTrue);

          final timeline = await scheduler.growthTimeline(botHome);
          expect(
            timeline.commits.any(
              (c) =>
                  c.description.contains('[growth:default] create: jj-pointer-check'),
            ),
            isTrue,
          );
          expect(
            growthEvents.any(
              (e) =>
                  e.kind == 'skill_created' &&
                  e.skills.contains('jj-pointer-check'),
            ),
            isTrue,
          );

          // 3. Verify live active session overlay (TA-06): Segment 0 untouched, [Growth Notice] queued, sys_skill_read works immediately!
          expect(activeBootstrap.snapshotGeneration, 1);
          expect(
            activeBootstrap.pendingGrowthNotices
                .any((n) => n.contains('jj-pointer-check')),
            isTrue,
          );
          final readRes = await activeBootstrap.syscallGate.invoke(
            SyscallContext(
              pid: 1,
              sessionId: activeBootstrap.sessionId,
              capHandle: activeBootstrap.capHandle,
            ),
            SyscallRequest(
              name: 'sys_skill_read',
              args: const <String, dynamic>{'name': 'jj-pointer-check'},
            ),
          );
          expect(readRes.ok, isTrue);
          expect(
            readRes.value!['content'],
            contains('Always resolve relative `.jj/repo` files'),
          );

          // 4. Verify next Run session loads jj-pointer-check in Tier 1 <skill_catalog>.
          final nextBootstrap = KernelBootstrap.create(
            KernelBootstrapConfig(
              workspaceHostRoot: botHome,
              agentHomeDir: botHome,
              repoLockRegistry: repoLocks,
              providerExecutionQueue: providerQueue,
            ),
          );
          expect(
            nextBootstrap.contextSnapshot.compiledInstruction,
            contains('jj-pointer-check'),
          );

          await nextBootstrap.dispose();
          await activeBootstrap.dispose();
          await scheduler.dispose();
        },
      );

      test(
        'sys_skill_noop creates zero [growth:*] commits on mainline and cleans ws-retro',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_noop');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
          _jjCommit(botHome, '[genesis:default] init');

          final repoLocks = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          final noopDriver = _ScriptedLlmDriver(
            <Future<List<LlmStreamEvent>> Function(LlmChatRequest)>[
              (_) async {
                final tc = LlmToolCallSpec(
                  id: 'noop_1',
                  name: 'sys_skill_noop',
                  arguments: const <String, dynamic>{
                    'reason': 'Routine task with no reusable learning.',
                  },
                );
                return <LlmStreamEvent>[
                  LlmToolCallEvent(tc),
                  _done(toolCalls: <LlmToolCallSpec>[tc]),
                ];
              },
              (_) async => <LlmStreamEvent>[_done(content: 'Noop recorded.')],
            ],
          );

          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: RetrospectiveRunner(
              repoLockRegistry: repoLocks,
              providerQueue: providerQueue,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: noopDriver,
              },
            ),
          );

          final job = await scheduler.triggerReflectNow(
            agentHomeDir: botHome,
            personaId: 'default',
            originSessionId: 'sess_noop',
            wait: true,
          );

          expect(
            job.status,
            BackgroundJobStatus.noop,
            reason: job.result.errorMessage,
          );
          expect(job.result.integratedChangeId, isNull);
          expect(
            Directory(JjWorkspaceOps.retroWorkspaceRoot(botHome, job.jobId))
                .existsSync(),
            isFalse,
          );

          final timeline = await scheduler.growthTimeline(botHome);
          expect(
            timeline.commits.where((c) => c.description.contains('[growth:')),
            isEmpty,
          );

          await scheduler.dispose();
        },
      );

      test(
        'tentative -> verified auto-promotion boundary (2->3 successes, 66.7% stay vs 75.0% promote)',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_maturity');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');

          void writeSkill(String name, SkillTelemetryStats stats) {
            final dir = Directory(p.join(botHome, 'skills', name))
              ..createSync(recursive: true);
            File(p.join(dir.path, 'SKILL.md')).writeAsStringSync(
              SkillFrontmatterCodec.encode(
                name: name,
                description: 'Skill $name',
                bodyMarkdown: '# $name\nInstructions.',
                maturity: SkillMaturity.tentative,
                version: 1,
                stats: stats,
              ),
            );
          }

          // Case A: 2 -> 3 successes (100% >= 75%)
          writeSkill(
            'skill-promote-3',
            const SkillTelemetryStats(
              activatedCount: 1,
              successCount: 1,
              reworkCount: 0,
            ),
          );
          // Case B: 66.7% (4/6) stays tentative vs 75.0% (3/4) promotes
          writeSkill(
            'skill-stay-66',
            const SkillTelemetryStats(
              activatedCount: 5,
              successCount: 3,
              reworkCount: 2,
            ),
          );
          writeSkill(
            'skill-promote-75',
            const SkillTelemetryStats(
              activatedCount: 3,
              successCount: 2,
              reworkCount: 1,
            ),
          );
          _jjCommit(botHome, 'init skills');

          final growthEvents = <GrowthEvent>[];
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: JjRepositoryLockRegistry(),
            providerQueue: ProviderExecutionQueue(),
            onGrowthEvent: growthEvents.add,
          );

          ActivatedSkillRecord rec(String name) => ActivatedSkillRecord(
                name: name,
                version: 1,
                sha256: 'x',
                maturity: SkillMaturity.tentative,
                scope: SkillScope.persona,
                activatedAtUtc: '2026-11-29T00:00:00Z',
              );

          // Run 1 for skill-promote-3: success 1 -> 2 (stays tentative!)
          final r1 = await scheduler.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'default',
            sessionId: 's_mat',
            turnIndex: 1,
            userInput: 'hi',
            finalResponse: 'ok',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 1,
            mutatingOrExecCount: 0,
            activatedSkills: <ActivatedSkillRecord>[rec('skill-promote-3')],
          );
          expect(r1!.promotedSkills, isEmpty);

          // Run 2 for skill-promote-3: success 2 -> 3 (promotes to verified!)
          final r2 = await scheduler.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'default',
            sessionId: 's_mat',
            turnIndex: 2,
            userInput: 'hi',
            finalResponse: 'ok',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 1,
            mutatingOrExecCount: 0,
            activatedSkills: <ActivatedSkillRecord>[rec('skill-promote-3')],
          );
          expect(r2!.promotedSkills, equals(<String>['skill-promote-3']));
          expect(r2.promotionChangeId, isNotNull);

          // Run for skill-stay-66: (activated 6, success 4, rework 2 -> 66.7% < 75%) -> stays tentative!
          final rStay = await scheduler.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'default',
            sessionId: 's_mat',
            turnIndex: 3,
            userInput: 'hi',
            finalResponse: 'ok',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 1,
            mutatingOrExecCount: 0,
            activatedSkills: <ActivatedSkillRecord>[rec('skill-stay-66')],
          );
          expect(rStay!.promotedSkills, isEmpty);

          // Run for skill-promote-75: (activated 4, success 3, rework 1 -> 75.0% >= 75%) -> promotes!
          final rProm75 = await scheduler.onTurnCompleted(
            agentHomeDir: botHome,
            personaId: 'default',
            sessionId: 's_mat',
            turnIndex: 4,
            userInput: 'hi',
            finalResponse: 'ok',
            succeeded: true,
            suspended: false,
            toolCallsExecuted: 1,
            mutatingOrExecCount: 0,
            activatedSkills: <ActivatedSkillRecord>[rec('skill-promote-75')],
          );
          expect(rProm75!.promotedSkills, equals(<String>['skill-promote-75']));
          expect(
            growthEvents.where((e) => e.kind == 'skill_promoted').length,
            2,
          );

          await scheduler.dispose();
        },
      );

      test(
        'BackgroundJobScheduler serializes same personaId strictly FIFO (maxConcurrent == 1) '
        'while allowing distinct personas to run concurrently ([D-814])',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_serial');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
          _jjCommit(botHome, 'init');

          final tracker = _ConcurrencyTrackingExecutor(
            delay: const Duration(milliseconds: 50),
          );
          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: JjRepositoryLockRegistry(),
            providerQueue: ProviderExecutionQueue(),
            executor: tracker,
          );

          BackgroundJobRecord makeJob(String id, String persona) =>
              BackgroundJobRecord(
                jobId: id,
                kind: BackgroundJobKind.retrospective,
                status: BackgroundJobStatus.pending,
                agentHomeDir: botHome,
                personaId: persona,
                originSessionId: 's1',
                triggerReason: 'manual_reflect',
                createdAtUtc: '2026-11-29T00:00:00Z',
                updatedAtUtc: '2026-11-29T00:00:00Z',
              );

          final f1 = scheduler.enqueueJob(makeJob('rev_1', 'reviewer'), wait: true);
          final f2 = scheduler.enqueueJob(makeJob('rev_2', 'reviewer'), wait: true);
          final f3 = scheduler.enqueueJob(makeJob('arch_1', 'architect'), wait: true);

          await Future.wait<BackgroundJobRecord>(<Future<BackgroundJobRecord>>[
            f1,
            f2,
            f3,
          ]);

          expect(tracker.maxConcurrentByPersona['reviewer'], 1);
          expect(
            tracker.completionOrder.indexOf('rev_1'),
            lessThan(tracker.completionOrder.indexOf('rev_2')),
          );

          await scheduler.dispose();
        },
      );

      test(
        'concurrent human edit on mainline triggers First-Class Conflict guard -> conflict_pending '
        'with mainline @ completely clean (conflict == false) and ws-retro deleted ([D-814])',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_conflict');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
          final skillPath = p.join(botHome, 'skills', 'shared-guide', 'SKILL.md');
          Directory(p.dirname(skillPath)).createSync(recursive: true);
          File(skillPath).writeAsStringSync(
            SkillFrontmatterCodec.encode(
              name: 'shared-guide',
              description: 'Guide for testing conflicts.',
              bodyMarkdown: '# Guide\nLine A: original value\nLine B: stable',
              maturity: SkillMaturity.tentative,
              version: 1,
              stats: const SkillTelemetryStats(),
            ),
          );
          _jjCommit(botHome, 'init shared-guide');

          final repoLocks = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          final growthEvents = <GrowthEvent>[];

          // During RetrospectiveRunner's LLM step (after ws-retro-<jobId> was branched from base),
          // simulate a human editing the exact same line on mainline AND committing it!
          final conflictDriver = _ScriptedLlmDriver(
            <Future<List<LlmStreamEvent>> Function(LlmChatRequest)>[
              (_) async {
                // Human concurrently edits mainline SKILL.md on the exact same line!
                File(skillPath).writeAsStringSync(
                  SkillFrontmatterCodec.encode(
                    name: 'shared-guide',
                    description: 'Guide for testing conflicts.',
                    bodyMarkdown:
                        '# Guide\nLine A: HUMAN HAND-EDITED VALUE\nLine B: stable',
                    maturity: SkillMaturity.tentative,
                    version: 1,
                    stats: const SkillTelemetryStats(),
                  ),
                );
                _jjCommit(botHome, 'human manual edit on mainline');

                // Meanwhile RetrospectiveRunner patches the same line in ws-retro!
                final patchCall = LlmToolCallSpec(
                  id: 'patch_conflict_1',
                  name: 'sys_skill_patch',
                  arguments: const <String, dynamic>{
                    'name': 'shared-guide',
                    'summaryOfLearning': 'Update Line A from retrospective',
                    'oldBlock': 'Line A: original value',
                    'newBlock': 'Line A: RETROSPECTIVE LEARNED VALUE',
                  },
                );
                return <LlmStreamEvent>[
                  LlmToolCallEvent(patchCall),
                  _done(toolCalls: <LlmToolCallSpec>[patchCall]),
                ];
              },
              (_) async => <LlmStreamEvent>[_done(content: 'Patched.')],
            ],
          );

          final scheduler = BackgroundJobScheduler(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: RetrospectiveRunner(
              repoLockRegistry: repoLocks,
              providerQueue: providerQueue,
              llmDrivers: <LlmProviderId, LlmDriver>{
                LlmProviderId.localOllama: conflictDriver,
              },
            ),
            onGrowthEvent: growthEvents.add,
          );

          final job = await scheduler.triggerReflectNow(
            agentHomeDir: botHome,
            personaId: 'default',
            originSessionId: 'sess_conflict',
            wait: true,
          );

          // 1. Job is marked conflict_pending with conflictedChangeId and conflictedFiles.
          expect(
            job.status,
            BackgroundJobStatus.conflictPending,
            reason: job.result.errorMessage,
          );
          expect(job.result.conflictedChangeId, isNotNull);
          expect(job.result.conflictedFiles, isNotEmpty);
          expect(
            job.result.errorMessage,
            contains('CONFLICT_PENDING'),
          );

          // 2. ws-retro-<jobId> directory is completely cleaned up!
          expect(
            Directory(JjWorkspaceOps.retroWorkspaceRoot(botHome, job.jobId))
                .existsSync(),
            isFalse,
          );

          // 3. Mainline @ has conflict == false and preserves the human edit without conflict markers!
          final mainCheck = Process.runSync(
            'jj',
            const <String>[
              '--no-pager',
              'log',
              '--no-graph',
              '--ignore-working-copy',
              '-r',
              '@',
              '-T',
              JjWorkspaceOps.conflictsJsonTemplate,
            ],
            workingDirectory: botHome,
            environment: JjDriver.buildNonInteractiveEnvironment(),
          );
          expect(mainCheck.exitCode, 0);
          final mainJson =
              jsonDecode((mainCheck.stdout as String).trim()) as Map<String, dynamic>;
          expect(mainJson['conflict'], isFalse);

          final mainlineContent = File(skillPath).readAsStringSync();
          expect(mainlineContent, contains('HUMAN HAND-EDITED VALUE'));
          expect(mainlineContent, isNot(contains('<<<<<<<')));

          // 4. GrowthEvent and growthTimeline expose the conflict_pending job!
          expect(
            growthEvents.any((e) => e.kind == 'conflict_pending'),
            isTrue,
          );
          final timeline = await scheduler.growthTimeline(botHome);
          expect(timeline.conflictPendingJobs, hasLength(1));
          expect(
            timeline.conflictPendingJobs.single.jobId,
            job.jobId,
          );

          await scheduler.dispose();
        },
      );
    },
  );
}
