import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/growth_test_support.dart';

void _initJjRepo(String dirPath) => initJjRepoAt(dirPath);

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
    final personaId = GrowthJobRecordCodec.personaIdOf(job);
    final active = (activeByPersona[personaId] ?? 0) + 1;
    activeByPersona[personaId] = active;
    final prevMax = maxConcurrentByPersona[personaId] ?? 0;
    if (active > prevMax) {
      maxConcurrentByPersona[personaId] = active;
    }

    await Future<void>.delayed(delay);

    activeByPersona[personaId] = (activeByPersona[personaId] ?? 1) - 1;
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

      tearDown(() => safeDeleteDir(tempRoot));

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
          final scheduler = GrowthCoordinator(
            jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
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

          final completedRes = GrowthJobRecordCodec.resultOf(completedJob);
          expect(
            completedJob.status,
            BackgroundJobStatus.completed,
            reason: completedRes.errorMessage,
          );
          expect(completedRes.mutatedSkills, contains('jj-pointer-check'));
          expect(completedRes.integratedChangeId, isNotNull);

          // 1. Verify ws-retro-<jobId> directory is 100% cleaned up!
          final wsRetroDir = Directory(
            RetroWorkspaceNaming.retroWorkspaceRoot(
              botHome,
              completedJob.jobId,
            ),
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

          final scheduler = GrowthCoordinator(
            jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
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

          final noopRes = GrowthJobRecordCodec.resultOf(job);
          expect(
            job.status,
            BackgroundJobStatus.noop,
            reason: noopRes.errorMessage,
          );
          expect(noopRes.integratedChangeId, isNull);
          expect(
            Directory(RetroWorkspaceNaming.retroWorkspaceRoot(botHome, job.jobId))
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
          final scheduler = GrowthCoordinator(
            jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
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
          final scheduler = GrowthCoordinator(
            jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
            repoLockRegistry: JjRepositoryLockRegistry(),
            providerQueue: ProviderExecutionQueue(),
            executor: tracker,
          );

          Future<BackgroundJobRecord> enqueue(String id, String persona) =>
              scheduler.jobPort.enqueue(
                jobId: id,
                agentHomeDir: botHome,
                jobType: GrowthJobTypes.retrospective,
                scopeKey: GrowthJobRecordCodec.scopeKeyForPersona(persona),
                payload: GrowthJobRecordCodec.buildPayload(
                  personaId: persona,
                  originSessionId: 's1',
                  triggerReason: 'manual_reflect',
                  trajectory: const <String, dynamic>{},
                ),
                wait: true,
              );

          final f1 = enqueue('rev_1', 'reviewer');
          final f2 = enqueue('rev_2', 'reviewer');
          final f3 = enqueue('arch_1', 'architect');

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

          final scheduler = GrowthCoordinator(
            jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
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
          final conflictRes = GrowthJobRecordCodec.resultOf(job);
          expect(
            job.status,
            BackgroundJobStatus.conflictPending,
            reason: conflictRes.errorMessage,
          );
          expect(conflictRes.conflictedChangeId, isNotNull);
          expect(conflictRes.conflictedFiles, isNotEmpty);
          expect(
            conflictRes.errorMessage,
            contains('CONFLICT_PENDING'),
          );

          // 2. ws-retro-<jobId> directory is completely cleaned up!
          expect(
            Directory(RetroWorkspaceNaming.retroWorkspaceRoot(botHome, job.jobId))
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

      test(
        '[D-1301][D-1305] Drift #4 resolved: RetrospectiveRunner shares LlmRuntimeFactory '
        '(models.json openai-compat baseUrl, Ollama keepAlive, and shared OllamaMetadataClient)',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_drift4_retro');
          _initJjRepo(botHome);
          File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Retro Soul\n');
          File(p.join(botHome, 'AGENTS.md')).writeAsStringSync('# Retro Role\n');
          _jjCommit(botHome, '[genesis:default] init retro drift4');

          // Spin up a local loopback server acting as BOTH openai-compat and local-ollama.
          final compatPaths = <String>[];
          final ollamaKeepAlives = <Object?>[];
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          addTearDown(() => server.close(force: true));

          server.listen((req) async {
            final body = await utf8.decoder.bind(req).join();
            final path = req.uri.path;
            if (path == '/v1/chat/completions') {
              compatPaths.add(path);
              req.response
                ..statusCode = 200
                ..headers.contentType = ContentType.json
                ..write(
                  jsonEncode(<String, dynamic>{
                    'id': 'chatcmpl-retro-1',
                    'object': 'chat.completion',
                    'choices': <Map<String, dynamic>>[
                      <String, dynamic>{
                        'index': 0,
                        'finish_reason': 'tool_calls',
                        'message': <String, dynamic>{
                          'role': 'assistant',
                          'content': null,
                          'tool_calls': <Map<String, dynamic>>[
                            <String, dynamic>{
                              'id': 'call_noop_1',
                              'type': 'function',
                              'function': <String, dynamic>{
                                'name': 'sys_skill_noop',
                                'arguments': jsonEncode(<String, dynamic>{
                                  'reason': 'models.json baseUrl verified',
                                }),
                              },
                            },
                          ],
                        },
                      },
                    ],
                    'usage': <String, dynamic>{
                      'prompt_tokens': 16,
                      'completion_tokens': 8,
                    },
                  }),
                );
              await req.response.close();
              return;
            }
            if (path == '/api/ps') {
              req.response
                ..statusCode = 200
                ..headers.contentType = ContentType.json
                ..write(jsonEncode(<String, dynamic>{'models': <dynamic>[]}));
              await req.response.close();
              return;
            }
            if (path == '/api/show') {
              req.response
                ..statusCode = 200
                ..headers.contentType = ContentType.json
                ..write(
                  jsonEncode(<String, dynamic>{
                    'model_info': <String, dynamic>{
                      'general.architecture': 'gemma',
                      'gemma.context_length': 32768,
                    },
                  }),
                );
              await req.response.close();
              return;
            }
            if (path == '/api/chat') {
              final decoded = jsonDecode(body) as Map<String, dynamic>;
              ollamaKeepAlives.add(decoded['keep_alive']);
              final messages = (decoded['messages'] as List<dynamic>? ?? const []);
              final hasToolMsg = messages.any(
                (m) => m is Map && m['role'] == 'tool',
              );
              req.response
                ..statusCode = 200
                ..headers.contentType = ContentType.json
                ..writeln(
                  jsonEncode(<String, dynamic>{
                    'model': decoded['model'],
                    'message': hasToolMsg
                        ? <String, dynamic>{
                            'role': 'assistant',
                            'content': 'Done.',
                          }
                        : <String, dynamic>{
                            'role': 'assistant',
                            'content': '',
                            'tool_calls': <Map<String, dynamic>>[
                              <String, dynamic>{
                                'function': <String, dynamic>{
                                  'name': 'sys_skill_noop',
                                  'arguments': <String, dynamic>{
                                    'reason': 'ollama keepAlive verified',
                                  },
                                },
                              },
                            ],
                          },
                    'done': true,
                    'done_reason': 'stop',
                    'prompt_eval_count': 12,
                    'eval_count': 6,
                  }),
                );
              await req.response.close();
              return;
            }
            req.response.statusCode = 404;
            await req.response.close();
          });

          final compatBaseUrl = 'http://127.0.0.1:${server.port}/v1';
          final ollamaBaseUrl = 'http://127.0.0.1:${server.port}';
          final agentOsDir = Directory(p.join(botHome, '.agent_os'))
            ..createSync(recursive: true);
          File(p.join(agentOsDir.path, 'models.json')).writeAsStringSync('''
{
  "providers": {
    "openai-compat": {
      "enable": true,
      "baseUrl": "$compatBaseUrl"
    }
  }
}
''');

          final emptyEnv = LlmEnvLoader(
            sessionCwd: botHome,
            agentHomeDir: botHome,
            currentDirectoryPath: botHome,
            processEnvironment: const <String, String>{},
          );

          final runner = RetrospectiveRunner(
            repoLockRegistry: JjRepositoryLockRegistry(),
            providerQueue: ProviderExecutionQueue(),
            envLoader: emptyEnv,
            startupModel: 'openai-compat/retro-model',
            localOllamaBaseUrl: ollamaBaseUrl,
            keepAlive: '25m',
          );

          // 1. Inspect LlmRuntimeBundle built by RetrospectiveRunner.
          final bundle = runner.buildLlmRuntimeBundle(agentHomeDir: botHome);
          addTearDown(bundle.dispose);

          final compatDriver =
              bundle.router.driverFor(LlmProviderId.openaiCompat)
                  as LocalOpenAiCompatDriver;
          final localOllamaDriver =
              bundle.router.driverFor(LlmProviderId.localOllama)
                  as OllamaDriver;
          final cloudOllamaDriver =
              bundle.router.driverFor(LlmProviderId.ollamaCloud)
                  as OllamaDriver;
          final windowResolver =
              bundle.contextWindowResolver as ContextWindowResolver;

          expect(
            compatDriver.resolveEndpoint().toString(),
            equals('$compatBaseUrl/chat/completions'),
          );
          expect(localOllamaDriver.keepAlive, equals('25m'));
          expect(cloudOllamaDriver.keepAlive, equals('25m'));
          expect(
            identical(
              bundle.ollamaMetadataClient,
              localOllamaDriver.metadataClient,
            ),
            isTrue,
          );
          expect(
            identical(
              bundle.ollamaMetadataClient,
              cloudOllamaDriver.metadataClient,
            ),
            isTrue,
          );
          expect(
            identical(
              bundle.ollamaMetadataClient,
              windowResolver.ollamaMetadataClient,
            ),
            isTrue,
          );

          // 2. End-to-end RetrospectiveRunner.runJob targeting openai-compat via models.json baseUrl!
          final nowIso = DateTime.utc(2026, 12, 2).toIso8601String();
          final jobCompat = GrowthJobRecordCodec.createRecord(
            jobId: 'job_drift4_compat',
            agentHomeDir: botHome,
            personaId: 'default',
            originSessionId: 'sess_drift4',
            triggerReason: 'manual_reflect',
            status: BackgroundJobStatus.running,
            nowUtc: nowIso,
            trajectory: DistilledTrajectory(
              initialUserPrompt: 'Verify models.json openai-compat baseUrl',
              finalResponseSummary: 'Completed task.',
              outcome: 'succeeded',
            ).toJson(),
          );
          final compatRes = await runner.runJob(jobCompat);
          expect(
            compatRes.status,
            equals(BackgroundJobStatus.noop),
            reason: 'error=${compatRes.errorMessage}',
          );
          expect(compatPaths, isNotEmpty);

          // 3. End-to-end RetrospectiveRunner.runJob targeting local-ollama verifies keep_alive!
          final ollamaRunner = RetrospectiveRunner(
            repoLockRegistry: JjRepositoryLockRegistry(),
            providerQueue: ProviderExecutionQueue(),
            envLoader: emptyEnv,
            startupModel: 'local-ollama/retro-model',
            localOllamaBaseUrl: ollamaBaseUrl,
            keepAlive: '25m',
          );
          final jobOllama = GrowthJobRecordCodec.createRecord(
            jobId: 'job_drift4_ollama',
            agentHomeDir: botHome,
            personaId: 'default',
            originSessionId: 'sess_drift4',
            triggerReason: 'manual_reflect',
            status: BackgroundJobStatus.running,
            nowUtc: nowIso,
            trajectory: DistilledTrajectory(
              initialUserPrompt: 'Verify Ollama keep_alive propagation',
              finalResponseSummary: 'Completed task.',
              outcome: 'succeeded',
            ).toJson(),
          );
          final ollamaRes = await ollamaRunner.runJob(jobOllama);
          expect(
            ollamaRes.status,
            equals(BackgroundJobStatus.noop),
            reason: 'error=${ollamaRes.errorMessage}',
          );
          expect(ollamaKeepAlives, isNotEmpty);
          expect(ollamaKeepAlives, everyElement(equals('25m')));
        },
      );

      test(
        'SkillMaturityEvaluator enforces exact >=3 successes and >=75% promotion boundary (migrated from domain_contracts_test)',
        () {
          // 2/2 (100%) -> stays tentative (< 3 successes)
          expect(
            SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
              currentMaturity: SkillMaturity.tentative,
              stats: const SkillTelemetryStats(
                activatedCount: 2,
                successCount: 2,
                reworkCount: 0,
              ),
            ),
            isFalse,
          );
          // 3/3 (100%) -> promotes to verified
          expect(
            SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
              currentMaturity: SkillMaturity.tentative,
              stats: const SkillTelemetryStats(
                activatedCount: 3,
                successCount: 3,
                reworkCount: 0,
              ),
            ),
            isTrue,
          );
          // 3/4 (75.0%) -> promotes to verified
          expect(
            SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
              currentMaturity: SkillMaturity.tentative,
              stats: const SkillTelemetryStats(
                activatedCount: 4,
                successCount: 3,
                reworkCount: 1,
              ),
            ),
            isTrue,
          );
          // 4/6 (66.7%) -> stays tentative
          expect(
            SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
              currentMaturity: SkillMaturity.tentative,
              stats: const SkillTelemetryStats(
                activatedCount: 6,
                successCount: 4,
                reworkCount: 2,
              ),
            ),
            isFalse,
          );
          // 2/3 (66.7%) -> stays tentative
          expect(
            SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
              currentMaturity: SkillMaturity.tentative,
              stats: const SkillTelemetryStats(
                activatedCount: 3,
                successCount: 2,
                reworkCount: 1,
              ),
            ),
            isFalse,
          );
          // Already verified/core -> false
          expect(
            SkillMaturityEvaluator.shouldPromoteTentativeToVerified(
              currentMaturity: SkillMaturity.verified,
              stats: const SkillTelemetryStats(
                activatedCount: 10,
                successCount: 10,
                reworkCount: 0,
              ),
            ),
            isFalse,
          );
        },
      );

      test(
        'RetroWorkspaceNaming sanitizes tokens and preserves ws-retro-* convention (migrated from jj_lock_registry_and_workspace_naming_test)',
        () {
          expect(
            RetroWorkspaceNaming.retroWorkspaceName('job/01:test'),
            equals('ws-retro-job_01_test'),
          );
          final root = RetroWorkspaceNaming.retroWorkspaceRoot(
            tempRoot.path,
            'job/01:test',
          );
          expect(root, endsWith(p.join('.agent_os', 'ws', 'retro_job_01_test')));
        },
      );

      test(
        'SkillTelemetryUpdater promotes tentative -> verified at exact 3 successes & >=75% and commits [growth:<personaId>] (migrated from five_tier_skills_and_snapshot_test)',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_telemetry_migrated');
          initBotHomeAt(botHome);
          final skillFile =
              File(p.join(botHome, 'skills', 'auto-promote', 'SKILL.md'));
          skillFile.parent.createSync(recursive: true);
          skillFile.writeAsStringSync(
            SkillFrontmatterCodec.encode(
              name: 'auto-promote',
              description: 'Starts tentative',
              bodyMarkdown: '# Body\nStep 1',
              maturity: SkillMaturity.tentative,
              version: 1,
              stats: const SkillTelemetryStats(),
            ),
          );

          final jjDriver = JjDriver.forWorkspace(botHome);
          final updater = SkillTelemetryUpdater(
            jjDriver: jjDriver,
            clock: () => DateTime.utc(2026, 11, 29, 10, 0, 0),
          );

          var res = await updater.recordRunOutcome(
            agentHomeDir: botHome,
            personaId: 'default',
            activatedSkillNames: const <String>['auto-promote'],
            succeeded: true,
            originSessionId: 'sess_1',
          );
          expect(res.ok, isTrue);
          expect(res.value!.hasPromotions, isFalse);

          res = await updater.recordRunOutcome(
            agentHomeDir: botHome,
            personaId: 'default',
            activatedSkillNames: const <String>['auto-promote'],
            succeeded: true,
            originSessionId: 'sess_2',
          );
          expect(res.ok, isTrue);
          expect(res.value!.hasPromotions, isFalse);

          res = await updater.recordRunOutcome(
            agentHomeDir: botHome,
            personaId: 'default',
            activatedSkillNames: const <String>['auto-promote'],
            succeeded: false,
            originSessionId: 'sess_3',
          );
          expect(res.ok, isTrue);
          expect(res.value!.hasPromotions, isFalse);

          res = await updater.recordRunOutcome(
            agentHomeDir: botHome,
            personaId: 'default',
            activatedSkillNames: const <String>['auto-promote'],
            succeeded: true,
            originSessionId: 'sess_4',
          );
          expect(res.ok, isTrue);
          expect(res.value!.hasPromotions, isTrue);
          expect(res.value!.promotedSkills, equals(<String>['auto-promote']));
          expect(res.value!.promotionChangeId, isNotNull);

          final parsed =
              SkillFrontmatterCodec.parse(skillFile.readAsStringSync());
          expect(parsed.ok, isTrue);
          expect(parsed.document!.maturity, equals(SkillMaturity.verified));
          expect(parsed.document!.stats.activatedCount, equals(4));
          expect(parsed.document!.stats.successCount, equals(3));
          expect(parsed.document!.stats.reworkCount, equals(1));
        },
      );

      test(
        'RetrospectiveRunner uses target persona preferredReasoningEffort without CLI/session leakage (migrated from reasoning_effort_runtime_integration_test)',
        () async {
          final botHome = p.join(tempRoot.path, 'bot_home_retro_effort');
          initBotHomeAt(
            botHome,
            personas: const <String>['architect'],
            extraFiles: <String, String>{
              p.join('profiles', 'architect', 'profile.yaml'):
                  'display_name: "Architect"\npreferred_reasoning_effort: "high"\n',
            },
          );

          final repoLocks = JjRepositoryLockRegistry();
          final providerQueue = ProviderExecutionQueue();
          var step = 0;
          final driver = ScriptedFakeLlmDriver(
            providerId: LlmProviderId.localOllama,
            onChat: (req, _) async {
              step += 1;
              if (step == 1) {
                return <LlmStreamEvent>[
                  makeLlmDoneEvent(
                    toolCalls: <LlmToolCallSpec>[
                      LlmToolCallSpec(
                        id: 'r1',
                        name: 'sys_skill_noop',
                        arguments: const <String, dynamic>{
                          'reason': 'no changes needed',
                        },
                      ),
                    ],
                  ),
                ];
              }
              return <LlmStreamEvent>[
                makeLlmDoneEvent(content: 'retrospective complete'),
              ];
            },
          );

          final runner = RetrospectiveRunner(
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            llmDrivers: <LlmProviderId, LlmDriver>{
              LlmProviderId.localOllama: driver,
            },
            contextWindowSource: const FixedContextWindowSource(),
            startupModel: 'local-ollama/gemma4:12b',
          );
          final coordinator = GrowthCoordinator(
            jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
            repoLockRegistry: repoLocks,
            providerQueue: providerQueue,
            executor: runner,
          );
          addTearDown(coordinator.dispose);

          final completedJob = await coordinator.triggerReflectNow(
            agentHomeDir: botHome,
            personaId: 'architect',
            originSessionId: 'sess_1',
            wait: true,
          );
          expect(
            completedJob.status,
            equals(BackgroundJobStatus.noop),
            reason: GrowthJobRecordCodec.resultOf(completedJob).errorMessage,
          );
          expect(driver.requests, isNotEmpty);
          expect(
            driver.requests.first.reasoningEffort,
            equals(ReasoningEffort.high),
          );
        },
      );
    },
  );
}
