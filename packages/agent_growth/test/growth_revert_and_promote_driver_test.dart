import 'dart:convert';
import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/growth_test_support.dart';

Directory _createTempDir(String prefix) => createTempTestDir(prefix);

ProcessResult _runJj(String repoDir, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: repoDir,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  return res;
}

String _initBotHomeRepo(String repoDir) {
  void mustJj(List<String> args) {
    final res = _runJj(repoDir, args);
    expect(
      res.exitCode,
      equals(0),
      reason: 'jj ${args.join(' ')} failed: ${res.stderr}',
    );
  }

  mustJj(const <String>['git', 'init', '--colocate']);
  mustJj(const <String>['config', 'set', '--repo', 'user.name', 'WP2 Bot']);
  mustJj(
    const <String>[
      'config',
      'set',
      '--repo',
      'user.email',
      'wp2-bot@example.com',
    ],
  );
  File(p.join(repoDir, 'SOUL.md')).writeAsStringSync('# Bot Soul\n');
  File(p.join(repoDir, 'AGENTS.md')).writeAsStringSync('# Bot Agents\n');
  File(p.join(repoDir, 'MEMORY.md')).writeAsStringSync('# Bot Memory\n');
  mustJj(const <String>[
    'describe',
    '-m',
    '[genesis:default] Initialize partner bot persona',
  ]);
  final genesisId = (_runJj(
    repoDir,
    const <String>[
      'log',
      '--no-graph',
      '-r',
      '@',
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ],
  ).stdout as String)
      .trim();
  mustJj(const <String>['new', '-m', 'agent-os: working change']);
  return genesisId;
}

String _writeAndCommitGrowthSkill({
  required String repoDir,
  required String personaId,
  required String skillName,
  required String description,
  required String body,
  SkillMaturity maturity = SkillMaturity.tentative,
  required String commitMessage,
}) {
  final relDir = personaId == 'default'
      ? p.posix.join('skills', skillName)
      : p.posix.join('profiles', personaId, 'skills', skillName);
  final relPath = p.posix.join(relDir, 'SKILL.md');
  final file = File(p.joinAll(<String>[repoDir, ...relPath.split('/')]))
    ..createSync(recursive: true);
  final encoded = SkillFrontmatterCodec.encode(
    name: skillName,
    description: description,
    bodyMarkdown: body,
    maturity: maturity,
  );
  file.writeAsStringSync(encoded);

  final commitRes = _runJj(
    repoDir,
    <String>['commit', '-m', commitMessage, relPath],
  );
  expect(
    commitRes.exitCode,
    equals(0),
    reason: 'jj commit failed: ${commitRes.stderr}',
  );
  final idRes = _runJj(
    repoDir,
    const <String>[
      'log',
      '--no-graph',
      '-r',
      '@-',
      '--ignore-working-copy',
      '-T',
      'change_id.short(12)',
    ],
  );
  expect(idRes.exitCode, equals(0));
  return (idRes.stdout as String).trim();
}

void main() {
  group('Path-scoped SkillTelemetryUpdater + SharedSkillPromoter + GrowthRevertDriver [D-911], [D-913]', () {
    test('RV-003: uncommitted card.md on @ is never pulled into verified promotion or shared promotion commits, and survives growth_revert byte-for-byte', () async {
      final botHome = _createTempDir('fm_wp2_path_scoped_');
      _initBotHomeRepo(botHome.path);

      // 1. Seed a tentative personal skill for `implementer` with companion resource files.
      final skillDir = p.join(
        botHome.path,
        'profiles',
        'implementer',
        'skills',
        'safe-refactor',
      );
      _writeAndCommitGrowthSkill(
        repoDir: botHome.path,
        personaId: 'implementer',
        skillName: 'safe-refactor',
        description: 'Safe refactoring checklist for Dart packages',
        body: '# Safe Refactor\n1. Run dart analyze\n2. Keep diff minimal',
        maturity: SkillMaturity.tentative,
        commitMessage: '[growth:implementer] create: safe-refactor',
      );
      File(p.join(skillDir, 'references', 'checklist.md'))
        ..createSync(recursive: true)
        ..writeAsStringSync('# Checklist\n- Check invariants\n');
      File(p.join(skillDir, 'templates', 'patch.tmpl'))
        ..createSync(recursive: true)
        ..writeAsStringSync('template body\n');
      File(p.join(skillDir, 'scripts', 'verify.txt'))
        ..createSync(recursive: true)
        ..writeAsStringSync('verify step\n');
      expect(
        _runJj(
          botHome.path,
          const <String>[
            'commit',
            '-m',
            '[growth:implementer] patch: add resources to safe-refactor',
            'profiles/implementer/skills/safe-refactor',
          ],
        ).exitCode,
        equals(0),
      );

      // 2. Write an uncommitted board/cards/card_01/card.md on main `@`!
      final cardPath = p.join(
        botHome.path,
        'board',
        'cards',
        'card_01',
        'card.md',
      );
      File(cardPath)
        ..createSync(recursive: true)
        ..writeAsStringSync(
          '# Active card on main @\n\nMust never be swept into [growth:*] commits!\n',
        );
      final originalCardBytes = File(cardPath).readAsBytesSync();

      final lockRegistry = JjRepositoryLockRegistry();
      final jjDriver = JjDriver.forWorkspace(
        botHome.path,
        lockRegistry: lockRegistry,
      );
      final telemetryUpdater = SkillTelemetryUpdater(jjDriver: jjDriver);
      final promoter = SharedSkillPromoter(lockRegistry: lockRegistry);
      final revertDriver = GrowthRevertDriver(lockRegistry: lockRegistry);

      // 3. Before 3rd success, skill is tentative -> shared promotion must be rejected!
      final earlyPromote = await promoter.promoteShared(
        agentHomeDir: botHome.path,
        personaId: 'implementer',
        skillName: 'safe-refactor',
      );
      expect(earlyPromote.ok, isFalse);
      expect(earlyPromote.error!.code, equals(SyscallErrorCode.eperm));
      expect(
        earlyPromote.error!.reason,
        equals('SKILL_NOT_VERIFIED_FOR_SHARED'),
      );

      // 4. Record 3 successful runs -> triggers automatic tentative -> verified promotion.
      String? verifiedChangeId;
      for (var i = 1; i <= 3; i++) {
        final res = await telemetryUpdater.recordRunOutcome(
          agentHomeDir: botHome.path,
          personaId: 'implementer',
          activatedSkillNames: const <String>['safe-refactor'],
          succeeded: true,
          originSessionId: 'card_sess_$i',
        );
        expect(res.ok, isTrue, reason: '${res.error}');
        if (i < 3) {
          expect(res.value!.hasPromotions, isFalse);
        } else {
          expect(res.value!.promotedSkills, equals(const <String>['safe-refactor']));
          verifiedChangeId = res.value!.promotionChangeId;
        }
      }
      expect(verifiedChangeId, isNotNull);

      // Confirm the [growth:implementer] promote commit contains ONLY the SKILL.md, NOT card.md!
      final promoteDiff = _runJj(
        botHome.path,
        <String>['diff', '--summary', '-r', verifiedChangeId!],
      );
      expect(promoteDiff.exitCode, equals(0));
      final promoteSummary = (promoteDiff.stdout as String).replaceAll('\\', '/');
      expect(
        promoteSummary,
        contains('profiles/implementer/skills/safe-refactor/SKILL.md'),
      );
      expect(promoteSummary, isNot(contains('board/cards/card_01/card.md')));
      expect(File(cardPath).readAsBytesSync(), equals(originalCardBytes));

      // 5. Create Phase 2 proposal JSON and run SharedSkillPromoter.
      final proposalFile = File(
        p.join(
          botHome.path,
          'board',
          'proposals',
          'shared_skill_implementer_safe-refactor.json',
        ),
      )..createSync(recursive: true);
      proposalFile.writeAsStringSync(
        '${const JsonEncoder.withIndent('  ').convert(<String, dynamic>{
          'schemaVersion': 1,
          'status': 'proposed',
          'personaId': 'implementer',
          'skillName': 'safe-refactor',
          'reason': 'Useful across all personas',
        })}\n',
      );

      final sharedRes = await promoter.promoteShared(
        agentHomeDir: botHome.path,
        personaId: 'implementer',
        skillName: 'safe-refactor',
      );
      expect(sharedRes.ok, isTrue, reason: '${sharedRes.error}');
      final sharedInfo = sharedRes.value!;
      expect(sharedInfo.jjChangeId, isNotNull);
      expect(
        sharedInfo.commitDescription,
        startsWith('[growth:shared] promote_shared: safe-refactor'),
      );
      expect(sharedInfo.proposalUpdated, isTrue);
      expect(
        sharedInfo.copiedResourceFiles,
        containsAll(<String>[
          'references/checklist.md',
          'templates/patch.tmpl',
          'scripts/verify.txt',
        ]),
      );

      // Shared files copied & proposal status updated to 'promoted'.
      expect(
        File(p.join(botHome.path, 'shared', 'skills', 'safe-refactor', 'SKILL.md'))
            .existsSync(),
        isTrue,
      );
      expect(
        File(
          p.join(
            botHome.path,
            'shared',
            'skills',
            'safe-refactor',
            'references',
            'checklist.md',
          ),
        ).existsSync(),
        isTrue,
      );
      final updatedProposal =
          jsonDecode(proposalFile.readAsStringSync()) as Map<String, dynamic>;
      expect(updatedProposal['status'], equals('promoted'));
      expect(updatedProposal['promotedAtUtc'], isNotNull);

      // Confirm [growth:shared] commit did NOT pull in board/cards/card_01/card.md!
      final sharedDiff = _runJj(
        botHome.path,
        <String>['diff', '--summary', '-r', sharedInfo.jjChangeId!],
      );
      expect(sharedDiff.exitCode, equals(0));
      final sharedSummary = (sharedDiff.stdout as String).replaceAll('\\', '/');
      expect(sharedSummary, contains('shared/skills/safe-refactor/SKILL.md'));
      expect(
        sharedSummary,
        contains('board/proposals/shared_skill_implementer_safe-refactor.json'),
      );
      expect(sharedSummary, isNot(contains('board/cards/card_01/card.md')));
      expect(File(cardPath).readAsBytesSync(), equals(originalCardBytes));

      // 6. Revert [growth:shared] commit, then revert verified promotion commit.
      //    Verify board/cards/card_01/card.md stays byte-for-byte identical across BOTH reverts!
      final revertShared = await revertDriver.revert(
        agentHomeDir: botHome.path,
        changeId: sharedInfo.jjChangeId!,
      );
      expect(revertShared.ok, isTrue, reason: '${revertShared.error}');
      expect(revertShared.value!.personaId, equals('shared'));
      expect(
        File(p.join(botHome.path, 'shared', 'skills', 'safe-refactor', 'SKILL.md'))
            .existsSync(),
        isFalse,
      );
      expect(File(cardPath).readAsBytesSync(), equals(originalCardBytes));

      final revertVerified = await revertDriver.revert(
        agentHomeDir: botHome.path,
        changeId: verifiedChangeId,
      );
      expect(revertVerified.ok, isTrue, reason: '${revertVerified.error}');
      expect(revertVerified.value!.personaId, equals('implementer'));
      final revertedSkillDoc = SkillFrontmatterCodec.parse(
        File(p.join(skillDir, 'SKILL.md')).readAsStringSync(),
      );
      expect(revertedSkillDoc.ok, isTrue);
      expect(revertedSkillDoc.document!.maturity, equals(SkillMaturity.tentative));
      expect(File(cardPath).readAsBytesSync(), equals(originalCardBytes));
    });

    test('GrowthRevertDriver preserves concurrent ws-card-* workspace and uncommitted edits, and abandons cleanly on conflict', () async {
      final botHome = _createTempDir('fm_wp2_revert_ws_');
      final genesisId = _initBotHomeRepo(botHome.path);

      final lockRegistry = JjRepositoryLockRegistry();
      final jjDriver = JjDriver.forWorkspace(
        botHome.path,
        lockRegistry: lockRegistry,
      );
      final revertDriver = GrowthRevertDriver(lockRegistry: lockRegistry);

      // 1. Allocate a concurrent card workspace with uncommitted work.
      final wsRes = await jjDriver.allocateNamedWorkspace(
        workspaceName: 'ws-card-card_parallel',
        workspaceRoot: p.join(
          botHome.path,
          '.agent_os',
          'ws',
          'card_card_parallel',
        ),
        description: 'card(card_parallel): concurrent edit',
      );
      expect(wsRes.ok, isTrue, reason: '${wsRes.error}');
      final ws = wsRes.value!;
      final cardWorkFile = File(p.join(ws.workspaceRoot, 'work_in_progress.txt'));
      cardWorkFile.writeAsStringSync('concurrent uncommitted card work\n');

      // 2. Create two independent growth commits G1 (bad-skill) and G2 (good-skill).
      final g1 = _writeAndCommitGrowthSkill(
        repoDir: botHome.path,
        personaId: 'implementer',
        skillName: 'bad-skill',
        description: 'Bad habit skill',
        body: '# Bad Skill\nDo something wrong.',
        commitMessage: '[growth:implementer] create: bad-skill',
      );
      final g2 = _writeAndCommitGrowthSkill(
        repoDir: botHome.path,
        personaId: 'implementer',
        skillName: 'good-skill',
        description: 'Good habit skill',
        body: '# Good Skill\nDo something right.',
        commitMessage: '[growth:implementer] create: good-skill',
      );
      expect(g1, isNotEmpty);
      expect(g2, isNotEmpty);

      // 3. Reject non-growth ([genesis:default]) commit with EPERM: NOT_A_GROWTH_COMMIT.
      final genesisRevert = await revertDriver.revert(
        agentHomeDir: botHome.path,
        changeId: genesisId,
      );
      expect(genesisRevert.ok, isFalse);
      expect(genesisRevert.error!.code, equals(SyscallErrorCode.eperm));
      expect(genesisRevert.error!.reason, equals('NOT_A_GROWTH_COMMIT'));

      // 4. Revert G1 (bad-skill) while G2 (good-skill) and ws-card-card_parallel exist.
      final revertG1 = await revertDriver.revert(
        agentHomeDir: botHome.path,
        changeId: g1,
      );
      expect(revertG1.ok, isTrue, reason: '${revertG1.error}');

      // Verify bad-skill removed, good-skill intact, ws-card-card_parallel intact!
      expect(
        File(
          p.join(
            botHome.path,
            'profiles',
            'implementer',
            'skills',
            'bad-skill',
            'SKILL.md',
          ),
        ).existsSync(),
        isFalse,
      );
      expect(
        File(
          p.join(
            botHome.path,
            'profiles',
            'implementer',
            'skills',
            'good-skill',
            'SKILL.md',
          ),
        ).existsSync(),
        isTrue,
      );
      expect(
        cardWorkFile.readAsStringSync(),
        equals('concurrent uncommitted card work\n'),
      );
      final wsListRes = await jjDriver.listWorkspaces();
      expect(wsListRes.ok, isTrue);
      expect(
        wsListRes.value!.any((w) => w['name'] == 'ws-card-card_parallel'),
        isTrue,
      );

      // 5. Conflict scenario: create dup-skill (C1), then patch dup-skill (C2), then try reverting C1.
      final c1 = _writeAndCommitGrowthSkill(
        repoDir: botHome.path,
        personaId: 'implementer',
        skillName: 'dup-skill',
        description: 'Initial dup skill',
        body: '# Dup Skill\nLine A\nLine B\n',
        commitMessage: '[growth:implementer] create: dup-skill',
      );
      _writeAndCommitGrowthSkill(
        repoDir: botHome.path,
        personaId: 'implementer',
        skillName: 'dup-skill',
        description: 'Patched dup skill',
        body: '# Dup Skill\nLine A modified\nLine B modified\n',
        commitMessage: '[growth:implementer] patch: dup-skill',
      );
      final dupFile = File(
        p.join(
          botHome.path,
          'profiles',
          'implementer',
          'skills',
          'dup-skill',
          'SKILL.md',
        ),
      );
      final beforeConflictBytes = dupFile.readAsBytesSync();

      final conflictRes = await revertDriver.revert(
        agentHomeDir: botHome.path,
        changeId: c1,
      );
      expect(conflictRes.ok, isFalse);
      expect(conflictRes.error!.code, equals(SyscallErrorCode.econflict));
      expect(conflictRes.error!.reason, equals('GROWTH_REVERT_CONFLICT'));
      expect(conflictRes.error!.hint, isNotNull);
      expect(
        conflictRes.error!.details!['conflictedFiles'] as List<dynamic>,
        isNotEmpty,
      );

      // Verify main `@` has no conflicts, dup-skill unchanged, concurrent ws untouched,
      // and no conflicted commits remain in the repository graph!
      expect(dupFile.readAsBytesSync(), equals(beforeConflictBytes));
      expect(
        cardWorkFile.readAsStringSync(),
        equals('concurrent uncommitted card work\n'),
      );
      final mainConflictCheck = await jjDriver.inspectConflictsNonDestructive(
        rev: '@',
      );
      expect(mainConflictCheck.ok, isTrue);
      expect(mainConflictCheck.value!['hasConflicts'], isFalse);

      final anyConflicted = _runJj(
        botHome.path,
        const <String>[
          'log',
          '--no-graph',
          '-r',
          'conflicts()',
          '--ignore-working-copy',
          '-T',
          r'change_id.short(12) ++ "\n"',
        ],
      );
      expect(anyConflicted.exitCode, equals(0));
      expect((anyConflicted.stdout as String).trim(), isEmpty);

      // 6. TA-P4-03: listGrowthCommits finds commits via substring: revset (no glob:).
      final listRes = await revertDriver.listGrowthCommits(botHome.path);
      expect(listRes.ok, isTrue);
      expect(listRes.value!.length, greaterThanOrEqualTo(4));
    });

    test('GrowthRevertDriver Case A discards conflict_pending job and rejects non-conflict_pending jobs', () async {
      final botHome = _createTempDir('fm_wp2_conflict_job_');
      _initBotHomeRepo(botHome.path);

      // Create an unintegrated side-branch commit to simulate a conflict_pending job change.
      final sideRes = _runJj(
        botHome.path,
        const <String>[
          'new',
          '--no-edit',
          '@-',
          '-m',
          '[growth:implementer] conflict_pending staging',
        ],
      );
      expect(sideRes.exitCode, equals(0), reason: '${sideRes.stderr}');
      final sideIdRes = _runJj(
        botHome.path,
        const <String>[
          'log',
          '--no-graph',
          '-r',
          'description(substring:"conflict_pending staging")',
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
      );
      final conflictedChangeId = (sideIdRes.stdout as String).trim();
      expect(conflictedChangeId, isNotEmpty);

      final jobStore = BackgroundJobStore(agentHomeDir: botHome.path);
      await jobStore.save(
        GrowthJobRecordCodec.createRecord(
          jobId: 'job_conflict_01',
          agentHomeDir: botHome.path,
          personaId: 'implementer',
          originSessionId: 'sess_1',
          triggerReason: 'card_done',
          trajectory: const <String, dynamic>{},
          status: BackgroundJobStatus.conflictPending,
          nowUtc: '2026-11-29T12:00:00.000Z',
          result: GrowthJobResult(
            conflictedChangeId: conflictedChangeId,
            conflictedFiles: const <String>[
              'profiles/implementer/skills/x/SKILL.md',
            ],
          ),
        ),
      );
      await jobStore.save(
        GrowthJobRecordCodec.createRecord(
          jobId: 'job_completed_01',
          agentHomeDir: botHome.path,
          personaId: 'implementer',
          originSessionId: 'sess_2',
          triggerReason: 'card_done',
          trajectory: const <String, dynamic>{},
          status: BackgroundJobStatus.completed,
          nowUtc: '2026-11-29T12:01:00.000Z',
        ),
      );
      final foreignJob = BackgroundJobRecord(
        jobId: 'job_foreign_01',
        serviceId: 'mock_worker',
        jobType: 'sync_index',
        scopeKey: 'repo:main',
        status: BackgroundJobStatus.conflictPending,
        agentHomeDir: botHome.path,
        createdAtUtc: '2026-11-29T12:02:00.000Z',
        updatedAtUtc: '2026-11-29T12:02:00.000Z',
        payload: const <String, dynamic>{'target': 'docs'},
      );
      await jobStore.save(foreignJob);
      final foreignRawBefore =
          File(jobStore.jobFilePath('job_foreign_01')).readAsStringSync();

      final revertDriver = GrowthRevertDriver();

      // Foreign service job must be rejected non-destructively with EPERM: NOT_A_GROWTH_JOB.
      final foreignDiscard = await revertDriver.revert(
        agentHomeDir: botHome.path,
        jobId: 'job_foreign_01',
      );
      expect(foreignDiscard.ok, isFalse);
      expect(foreignDiscard.error!.code, equals(SyscallErrorCode.eperm));
      expect(foreignDiscard.error!.reason, equals('NOT_A_GROWTH_JOB'));
      expect(
        File(jobStore.jobFilePath('job_foreign_01')).readAsStringSync(),
        equals(foreignRawBefore),
      );

      // Completed job must be rejected with ECONFLICT: JOB_NOT_CONFLICT_PENDING.
      final badDiscard = await revertDriver.revert(
        agentHomeDir: botHome.path,
        jobId: 'job_completed_01',
      );
      expect(badDiscard.ok, isFalse);
      expect(badDiscard.error!.code, equals(SyscallErrorCode.econflict));
      expect(badDiscard.error!.reason, equals('JOB_NOT_CONFLICT_PENDING'));

      // conflict_pending job is abandoned and marked cancelled.
      final okDiscard = await revertDriver.revert(
        agentHomeDir: botHome.path,
        jobId: 'job_conflict_01',
        reason: 'Discard stale retro',
      );
      expect(okDiscard.ok, isTrue, reason: '${okDiscard.error}');
      expect(okDiscard.value!.kind, equals('conflict_job_discarded'));
      expect(okDiscard.value!.discardedJobId, equals('job_conflict_01'));
      expect(okDiscard.value!.discardedChangeId, equals(conflictedChangeId));

      final reloadedJob = await jobStore.load('job_conflict_01');
      expect(reloadedJob.ok, isTrue);
      expect(reloadedJob.value!.status, equals(BackgroundJobStatus.cancelled));

      // Conflicted change was abandoned.
      final verifyGone = _runJj(
        botHome.path,
        <String>[
          'log',
          '--no-graph',
          '-r',
          conflictedChangeId,
          '--ignore-working-copy',
          '-T',
          'change_id.short(12)',
        ],
      );
      expect(verifyGone.exitCode, isNot(equals(0)));
    });

    test('SharedSkillPromoter handles missing skill (ENOENT) and direct verified promotion without proposal JSON', () async {
      final botHome = _createTempDir('fm_wp2_promote_direct_');
      _initBotHomeRepo(botHome.path);

      final promoter = SharedSkillPromoter();

      final missingRes = await promoter.promoteShared(
        agentHomeDir: botHome.path,
        personaId: 'default',
        skillName: 'does-not-exist',
      );
      expect(missingRes.ok, isFalse);
      expect(missingRes.error!.code, equals(SyscallErrorCode.enoent));
      expect(missingRes.error!.reason, equals('SKILL_NOT_FOUND'));

      _writeAndCommitGrowthSkill(
        repoDir: botHome.path,
        personaId: 'default',
        skillName: 'direct-verified',
        description: 'Directly verified skill without proposal JSON',
        body: '# Direct Verified\nWorks cleanly.',
        maturity: SkillMaturity.verified,
        commitMessage: '[growth:default] create: direct-verified',
      );

      final promoteRes = await promoter.promoteShared(
        agentHomeDir: botHome.path,
        personaId: 'default',
        skillName: 'direct-verified',
      );
      expect(promoteRes.ok, isTrue, reason: '${promoteRes.error}');
      expect(promoteRes.value!.proposalUpdated, isFalse);
      expect(promoteRes.value!.jjChangeId, isNotNull);
      expect(
        File(p.join(botHome.path, 'shared', 'skills', 'direct-verified', 'SKILL.md'))
            .existsSync(),
        isTrue,
      );
    });
  });
}
