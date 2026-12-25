import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/growth_test_support.dart';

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
    const <String>['--no-pager', 'new', '-m', 'agent-os: working change'],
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
        promptTokens: 10,
        completionTokens: 5,
        durationMs: 1,
      ),
      finishReason: toolCalls.isEmpty ? 'stop' : 'tool_calls',
    ),
  );
}

class _ScriptedLlmDriver implements LlmDriver {
  _ScriptedLlmDriver(this._handlers);

  final List<Future<List<LlmStreamEvent>> Function(LlmChatRequest)> _handlers;
  int _idx = 0;

  @override
  LlmProviderId get providerId => LlmProviderId.localOllama;

  @override
  Stream<LlmStreamEvent> chatStream(
    LlmChatRequest request, {
    CancellationToken? cancelToken,
  }) async* {
    final handler =
        _idx < _handlers.length ? _handlers[_idx] : _handlers.last;
    _idx += 1;
    for (final event in await handler(request)) {
      yield event;
    }
  }
}

void main() {
  group('SkillStatsConflictResolver unit tests', () {
    test('isSkillMarkdownPath validates repo-relative SKILL.md paths safely',
        () {
      expect(
        SkillStatsConflictResolver.isSkillMarkdownPath(
          'profiles/chato/skills/acceptance-evidence-review-gate/SKILL.md',
        ),
        isTrue,
      );
      expect(
        SkillStatsConflictResolver.isSkillMarkdownPath(
          r'skills\my-skill\SKILL.md',
        ),
        isTrue,
      );
      expect(
        SkillStatsConflictResolver.isSkillMarkdownPath(
          'profiles/chato/journal/2026-12-24.md',
        ),
        isFalse,
      );
      expect(
        SkillStatsConflictResolver.isSkillMarkdownPath('/skills/a/SKILL.md'),
        isFalse,
      );
      expect(
        SkillStatsConflictResolver.isSkillMarkdownPath('../skills/a/SKILL.md'),
        isFalse,
      );
    });

    test(
      'resolves concurrent mainline telemetry stats update vs retro patch cleanly',
      () {
        final base = SkillFrontmatterCodec.encode(
          name: 'review-gate',
          description: 'Gate review on real evidence.',
          bodyMarkdown: '# Review Gate\n- Rule 1: verify on device',
          requiredCapabilities: const <CapRight>{CapRight.read},
          maturity: SkillMaturity.tentative,
          version: 2,
          stats: const SkillTelemetryStats(
            activatedCount: 5,
            successCount: 2,
            reworkCount: 2,
            lastUsedAtUtc: '2026-12-24T09:16:12.000000Z',
            lastUpdatedAtUtc: '2026-12-24T09:28:58.000000Z',
          ),
        );

        final mainline = SkillFrontmatterCodec.encode(
          name: 'review-gate',
          description: 'Gate review on real evidence.',
          bodyMarkdown: '# Review Gate\n- Rule 1: verify on device',
          requiredCapabilities: const <CapRight>{CapRight.read},
          maturity: SkillMaturity.tentative,
          version: 2,
          stats: const SkillTelemetryStats(
            activatedCount: 6,
            successCount: 2,
            reworkCount: 3,
            lastUsedAtUtc: '2026-12-24T09:52:23.000000Z',
            lastUpdatedAtUtc: '2026-12-24T09:28:58.000000Z',
          ),
        );

        final retro = SkillFrontmatterCodec.encode(
          name: 'review-gate',
          description: 'Gate review on real evidence.',
          bodyMarkdown:
              '# Review Gate\n- Rule 1: verify on device\n- Rule 2: escalate rework loops',
          requiredCapabilities: const <CapRight>{CapRight.read},
          maturity: SkillMaturity.tentative,
          version: 3,
          stats: const SkillTelemetryStats(
            activatedCount: 5,
            successCount: 2,
            reworkCount: 2,
            lastUsedAtUtc: '2026-12-24T09:16:12.000000Z',
            lastUpdatedAtUtc: '2026-12-24T09:52:38.000000Z',
          ),
        );

        final res = SkillStatsConflictResolver.tryMergeThreeWay(
          baseContent: base,
          mainlineContent: mainline,
          retroContent: retro,
        );

        expect(res.resolved, isTrue, reason: res.reason);
        final parsed = SkillFrontmatterCodec.parse(res.mergedContent!);
        expect(parsed.ok, isTrue);
        final doc = parsed.document!;
        expect(doc.version, 3);
        expect(doc.maturity, SkillMaturity.tentative);
        expect(doc.bodyMarkdown, contains('Rule 2: escalate rework loops'));
        expect(doc.stats.activatedCount, 6);
        expect(doc.stats.successCount, 2);
        expect(doc.stats.reworkCount, 3);
        expect(doc.stats.lastUsedAtUtc, '2026-12-24T09:52:23.000000Z');
        expect(doc.stats.lastUpdatedAtUtc, '2026-12-24T09:52:38.000000Z');
      },
    );

    test(
      'preserves mainline tentative -> verified promotion and rollbackCorrection deltas',
      () {
        final base = SkillFrontmatterCodec.encode(
          name: 'probe-skill',
          description: 'Probe tool versions.',
          bodyMarkdown: '# Probe\nStep 1',
          maturity: SkillMaturity.tentative,
          version: 1,
          stats: const SkillTelemetryStats(
            activatedCount: 3,
            successCount: 2,
            reworkCount: 0,
            lastUsedAtUtc: '2026-12-24T08:00:00.000000Z',
            lastUpdatedAtUtc: '2026-12-24T07:00:00.000000Z',
          ),
        );

        final mainline = SkillFrontmatterCodec.encode(
          name: 'probe-skill',
          description: 'Probe tool versions.',
          bodyMarkdown: '# Probe\nStep 1',
          maturity: SkillMaturity.verified,
          version: 1,
          stats: const SkillTelemetryStats(
            activatedCount: 4,
            successCount: 1, // e.g., rollbackCorrection decremented success
            reworkCount: 1,
            lastUsedAtUtc: '2026-12-24T09:00:00.000000Z',
            lastUpdatedAtUtc: '2026-12-24T09:00:00.000000Z',
          ),
        );

        final retro = SkillFrontmatterCodec.encode(
          name: 'probe-skill',
          description: 'Probe tool versions.',
          bodyMarkdown: '# Probe\nStep 1\nStep 2',
          maturity: SkillMaturity.tentative,
          version: 2,
          stats: const SkillTelemetryStats(
            activatedCount: 3,
            successCount: 2,
            reworkCount: 0,
            lastUsedAtUtc: '2026-12-24T08:00:00.000000Z',
            lastUpdatedAtUtc: '2026-12-24T09:05:00.000000Z',
          ),
        );

        final res = SkillStatsConflictResolver.tryMergeThreeWay(
          baseContent: base,
          mainlineContent: mainline,
          retroContent: retro,
        );

        expect(res.resolved, isTrue, reason: res.reason);
        final doc = SkillFrontmatterCodec.parse(res.mergedContent!).document!;
        expect(doc.maturity, SkillMaturity.verified);
        expect(doc.version, 2);
        expect(doc.bodyMarkdown, contains('Step 2'));
        expect(doc.stats.activatedCount, 4);
        expect(doc.stats.successCount, 1);
        expect(doc.stats.reworkCount, 1);
        expect(doc.stats.lastUsedAtUtc, '2026-12-24T09:00:00.000000Z');
        expect(doc.stats.lastUpdatedAtUtc, '2026-12-24T09:05:00.000000Z');
      },
    );

    test('rejects real body conflict so conflict_pending guard stays intact',
        () {
      final base = SkillFrontmatterCodec.encode(
        name: 'guide',
        description: 'Guide.',
        bodyMarkdown: '# Guide\nLine A: original',
        maturity: SkillMaturity.tentative,
        version: 1,
        stats: const SkillTelemetryStats(activatedCount: 1),
      );
      final mainline = SkillFrontmatterCodec.encode(
        name: 'guide',
        description: 'Guide.',
        bodyMarkdown: '# Guide\nLine A: human edit',
        maturity: SkillMaturity.tentative,
        version: 1,
        stats: const SkillTelemetryStats(activatedCount: 2),
      );
      final retro = SkillFrontmatterCodec.encode(
        name: 'guide',
        description: 'Guide.',
        bodyMarkdown: '# Guide\nLine A: retro edit',
        maturity: SkillMaturity.tentative,
        version: 2,
        stats: const SkillTelemetryStats(
          activatedCount: 1,
          lastUpdatedAtUtc: '2026-12-24T10:00:00.000000Z',
        ),
      );

      final res = SkillStatsConflictResolver.tryMergeThreeWay(
        baseContent: base,
        mainlineContent: mainline,
        retroContent: retro,
      );

      expect(res.resolved, isFalse);
      expect(res.reason, contains('bodyMarkdown'));
    });

    test('rejects unknown custom frontmatter keys to avoid silent data loss',
        () {
      const base = '''
---
name: "custom"
description: "Has extra key"
maturity: tentative
version: 1
custom_owner: "team-a"
stats:
  activated_count: 1
  success_count: 0
  rework_count: 0
---

# Custom
Body
''';
      const mainline = '''
---
name: "custom"
description: "Has extra key"
maturity: tentative
version: 1
custom_owner: "team-a"
stats:
  activated_count: 2
  success_count: 1
  rework_count: 0
---

# Custom
Body
''';
      const retro = '''
---
name: "custom"
description: "Has extra key"
maturity: tentative
version: 2
custom_owner: "team-a"
stats:
  activated_count: 1
  success_count: 0
  rework_count: 0
  last_updated_at: "2026-12-24T10:00:00.000000Z"
---

# Custom
Body updated
''';

      final res = SkillStatsConflictResolver.tryMergeThreeWay(
        baseContent: base,
        mainlineContent: mainline,
        retroContent: retro,
      );

      expect(res.resolved, isFalse);
      expect(res.reason, contains('unsupported frontmatter keys'));
    });
  });

  group('RetroVcsIntegrator end-to-end stats conflict auto-resolution', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_stats_merge_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test(
      'auto-resolves SKILL.md stats-only conflict caused by concurrent SkillTelemetryUpdater on mainline @ and completes merge cleanly',
      () async {
        final botHome = p.join(tempRoot.path, 'bot_home_stats_merge');
        initJjRepoAt(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
        final skillPath = p.join(
          botHome,
          'profiles',
          'chato',
          'skills',
          'review-gate',
          'SKILL.md',
        );
        Directory(p.dirname(skillPath)).createSync(recursive: true);
        File(skillPath).writeAsStringSync(
          SkillFrontmatterCodec.encode(
            name: 'review-gate',
            description: 'Gate review on real evidence.',
            bodyMarkdown: '# Review Gate\n- Rule 1: original rule',
            requiredCapabilities: const <CapRight>{CapRight.read},
            maturity: SkillMaturity.tentative,
            version: 1,
            stats: const SkillTelemetryStats(
              activatedCount: 2,
              successCount: 1,
              reworkCount: 1,
              lastUsedAtUtc: '2026-12-24T09:00:00.000000Z',
              lastUpdatedAtUtc: '2026-12-24T08:00:00.000000Z',
            ),
          ),
        );
        _jjCommit(botHome, '[genesis:chato] Seed review-gate skill');

        final repoLocks = JjRepositoryLockRegistry();
        final providerQueue = ProviderExecutionQueue();
        final telemetryUpdater = SkillTelemetryUpdater(
          jjDriver: JjDriver.forWorkspace(botHome, lockRegistry: repoLocks),
          clock: () => DateTime.utc(2026, 12, 24, 9, 52, 23),
        );

        final retroDriver = _ScriptedLlmDriver(
          <Future<List<LlmStreamEvent>> Function(LlmChatRequest)>[
            (_) async {
              // Simulate SkillTelemetryUpdater mutating mainline @'s SKILL.md stats
              // while ws-retro-<jobId> is running its retrospective LLM turn.
              final telemetryRes = await telemetryUpdater.recordRunOutcome(
                agentHomeDir: botHome,
                personaId: 'chato',
                activatedSkillNames: const <String>['review-gate'],
                succeeded: false,
                originSessionId: 'sess_concurrent_telemetry',
              );
              expect(telemetryRes.ok, isTrue);

              final patchCall = LlmToolCallSpec(
                id: 'patch_review_gate',
                name: 'sys_skill_patch',
                arguments: const <String, dynamic>{
                  'name': 'review-gate',
                  'summaryOfLearning': 'Add rework-loop escalation rule',
                  'oldBlock': '- Rule 1: original rule',
                  'newBlock':
                      '- Rule 1: original rule\n- Rule 2: escalate rework loops',
                },
              );
              return <LlmStreamEvent>[
                LlmToolCallEvent(patchCall),
                _done(toolCalls: <LlmToolCallSpec>[patchCall]),
              ];
            },
            (_) async => <LlmStreamEvent>[
              _done(content: 'Patched review-gate with Rule 2.'),
            ],
          ],
        );

        final runner = RetrospectiveRunner(
          repoLockRegistry: repoLocks,
          providerQueue: providerQueue,
          clock: () => DateTime.utc(2026, 12, 24, 9, 52, 38),
          llmDrivers: <LlmProviderId, LlmDriver>{
            LlmProviderId.localOllama: retroDriver,
          },
        );

        final coordinator = GrowthCoordinator(
          jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
          repoLockRegistry: repoLocks,
          providerQueue: providerQueue,
          executor: runner,
        );

        final job = await coordinator.triggerReflectNow(
          agentHomeDir: botHome,
          personaId: 'chato',
          originSessionId: 'sess_chato_retro',
          wait: true,
        );

        final jobResult = GrowthJobRecordCodec.resultOf(job);
        expect(
          job.status,
          BackgroundJobStatus.completed,
          reason: jobResult.errorMessage,
        );
        expect(jobResult.integratedChangeId, isNotNull);
        expect(jobResult.conflictedChangeId, isNull);
        expect(jobResult.conflictedFiles, isEmpty);

        // 1. ws-retro-<jobId> is cleaned up.
        expect(
          Directory(RetroWorkspaceNaming.retroWorkspaceRoot(botHome, job.jobId))
              .existsSync(),
          isFalse,
        );

        // 2. No conflicted revisions remain anywhere in jj!
        final conflictsCheck = Process.runSync(
          'jj',
          const <String>[
            '--no-pager',
            'log',
            '--no-graph',
            '-r',
            'conflicts()',
            '-T',
            'change_id.short(12) ++ "\\n"',
          ],
          workingDirectory: botHome,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        expect(conflictsCheck.exitCode, 0);
        expect((conflictsCheck.stdout as String).trim(), isEmpty);

        // 3. Mainline SKILL.md contains BOTH telemetry stats AND retro patch!
        final rawMainlineSkill = File(skillPath).readAsStringSync();
        expect(rawMainlineSkill, isNot(contains('<<<<<<<')));
        final parsed = SkillFrontmatterCodec.parse(rawMainlineSkill);
        expect(parsed.ok, isTrue);
        final doc = parsed.document!;
        expect(doc.version, 2);
        expect(doc.bodyMarkdown, contains('Rule 2: escalate rework loops'));
        expect(doc.stats.activatedCount, 3);
        expect(doc.stats.successCount, 1);
        expect(doc.stats.reworkCount, 2);
        expect(doc.stats.lastUsedAtUtc, '2026-12-24T09:52:23.000Z');
        expect(doc.stats.lastUpdatedAtUtc, '2026-12-24T09:52:38.000Z');

        // 4. Growth timeline has no conflictPendingJobs and includes the patch.
        final timeline = await coordinator.growthTimeline(botHome);
        expect(timeline.conflictPendingJobs, isEmpty);
        expect(
          timeline.commits.any(
            (c) => c.description.contains('[growth:chato] patch: review-gate'),
          ),
          isTrue,
        );

        await coordinator.dispose();
      },
    );

    test(
      'still preserves conflict_pending when mainline has a real body edit alongside stats update',
      () async {
        final botHome = p.join(tempRoot.path, 'bot_home_real_conflict');
        initJjRepoAt(botHome);
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul');
        final skillPath = p.join(botHome, 'skills', 'guide', 'SKILL.md');
        Directory(p.dirname(skillPath)).createSync(recursive: true);
        File(skillPath).writeAsStringSync(
          SkillFrontmatterCodec.encode(
            name: 'guide',
            description: 'Guide.',
            bodyMarkdown: '# Guide\nLine A: original',
            maturity: SkillMaturity.tentative,
            version: 1,
            stats: const SkillTelemetryStats(
              activatedCount: 1,
              lastUpdatedAtUtc: '2026-12-24T08:00:00.000000Z',
            ),
          ),
        );
        _jjCommit(botHome, '[genesis:default] Seed guide');

        final repoLocks = JjRepositoryLockRegistry();
        final providerQueue = ProviderExecutionQueue();

        final retroDriver = _ScriptedLlmDriver(
          <Future<List<LlmStreamEvent>> Function(LlmChatRequest)>[
            (_) async {
              // Concurrent mainline edit changes BOTH stats AND body line A.
              File(skillPath).writeAsStringSync(
                SkillFrontmatterCodec.encode(
                  name: 'guide',
                  description: 'Guide.',
                  bodyMarkdown: '# Guide\nLine A: human mainline edit',
                  maturity: SkillMaturity.tentative,
                  version: 1,
                  stats: const SkillTelemetryStats(
                    activatedCount: 2,
                    lastUsedAtUtc: '2026-12-24T09:00:00.000000Z',
                    lastUpdatedAtUtc: '2026-12-24T08:00:00.000000Z',
                  ),
                ),
              );

              final patchCall = LlmToolCallSpec(
                id: 'patch_guide',
                name: 'sys_skill_patch',
                arguments: const <String, dynamic>{
                  'name': 'guide',
                  'summaryOfLearning': 'Update Line A from retrospective',
                  'oldBlock': 'Line A: original',
                  'newBlock': 'Line A: retro edit',
                },
              );
              return <LlmStreamEvent>[
                LlmToolCallEvent(patchCall),
                _done(toolCalls: <LlmToolCallSpec>[patchCall]),
              ];
            },
            (_) async => <LlmStreamEvent>[
              _done(content: 'Patched guide.'),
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
        final coordinator = GrowthCoordinator(
          jobPort: BackgroundJobEngine().scopeFor(GrowthJobTypes.serviceId),
          repoLockRegistry: repoLocks,
          providerQueue: providerQueue,
          executor: runner,
        );

        final job = await coordinator.triggerReflectNow(
          agentHomeDir: botHome,
          personaId: 'default',
          originSessionId: 'sess_real_conflict',
          wait: true,
        );

        expect(job.status, BackgroundJobStatus.conflictPending);
        final mainCheck = Process.runSync(
          'jj',
          const <String>[
            '--no-pager',
            'log',
            '--no-graph',
            '-r',
            '@',
            '-T',
            JjWorkspaceOps.conflictsJsonTemplate,
          ],
          workingDirectory: botHome,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        expect(mainCheck.exitCode, 0);
        final mainJson = jsonDecode((mainCheck.stdout as String).trim())
            as Map<String, dynamic>;
        expect(mainJson['conflict'], isFalse);
        expect(
          File(skillPath).readAsStringSync(),
          contains('human mainline edit'),
        );

        await coordinator.dispose();
      },
    );
  });
}
