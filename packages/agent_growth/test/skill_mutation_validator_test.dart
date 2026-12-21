import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_growth/agent_growth.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/growth_test_support.dart';

void main() {
  group('SkillMutationDriver 7 syscalls & Kernel Validator [D-810]', () {
    late Directory tempRoot;
    late Directory wsRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_mutation_');
      wsRoot = Directory(p.join(tempRoot.path, 'ws_retro'))
        ..createSync(recursive: true);
    });

    tearDown(() => safeDeleteDir(tempRoot));

    ProcessControlBlock buildPcb({
      required CapabilityTable cspace,
      ProtectionRing ring = ProtectionRing.ring2,
    }) {
      return ProcessControlBlock(
        pid: 1,
        name: 'test_proc',
        ring: ring,
        cspace: cspace,
        quota: const ResourceQuota(),
        namespace: VfsNamespace(workspaceHostRoot: wsRoot.path),
        memory: VirtualContextMemory(
          sessionId: 'sess_mut',
          systemInstruction: PinnedSystemInstruction(
            instruction: 'sys',
            tools: const <SyscallToolSchema>[],
          ),
        ),
      );
    }

    test('denies all 7 syscalls with EPERM when caller lacks CapRight.skillGrow',
        () async {
      final driver = SkillMutationDriver(
        workspaceRoot: wsRoot.path,
        personaId: 'default',
        personaAllowedCapabilitiesCeiling: const <CapRight>{
          CapRight.read,
          CapRight.vcsRead,
        },
        allowMemoryConsolidate: true,
      );

      // Standard LeadAgent and Ring 3 profiles never hold CapRight.skillGrow.
      final leadCspace = CapabilityTable.stage3LeadAgent();
      expect(leadCspace.allRights.contains(CapRight.skillGrow), isFalse);
      final leadPcb = buildPcb(cspace: leadCspace);
      final processTable = KernelProcessTable()..registerProcess(leadPcb);
      final redactor = SecretRedactor();
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler.alwaysAllow(),
        ),
        auditLogger: AuditLogger(
          workspaceHostRoot: wsRoot.path,
          sessionId: 'sess_mut',
          redactor: redactor,
        ),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: wsRoot.path,
        ),
        redactor: redactor,
      );
      driver.registerSyscalls(gate);
      final leadCapHandle = leadCspace.entries.first.handle;

      final calls = <MapEntry<String, Map<String, dynamic>>>[
        const MapEntry('sys_skill_noop', {'reason': 'none'}),
        const MapEntry('sys_skill_create', {
          'name': 'alpha',
          'description': 'desc',
          'bodyMarkdown': '# body',
        }),
        const MapEntry('sys_skill_patch', {
          'name': 'alpha',
          'summaryOfLearning': 'sum',
          'oldBlock': 'a',
          'newBlock': 'b',
        }),
        const MapEntry('sys_skill_consolidate', {
          'sourceSkillNames': ['a', 'b'],
          'targetName': 'c',
          'updatedDescription': 'desc',
          'mergedBodyMarkdown': '# body',
        }),
        const MapEntry('sys_skill_propose_shared', {
          'name': 'alpha',
          'reason': 'ready',
        }),
        const MapEntry('sys_memory_journal_append', {
          'entryMarkdown': 'entry',
        }),
        const MapEntry('sys_memory_consolidate', {
          'updatedMemoryMarkdown': '# mem',
        }),
      ];

      for (final call in calls) {
        final res = await gate.invoke(
          SyscallContext(
            sessionId: 'sess_mut',
            pid: 1,
            capHandle: leadCapHandle,
          ),
          SyscallRequest(name: call.key, args: call.value),
        );
        expect(res.ok, isFalse, reason: '${call.key} must be denied');
        expect(res.error?.code, equals(SyscallErrorCode.eperm));
        expect(res.error?.reason, equals('CAPABILITY_DENIED'));
      }
    });

    test(
        'executes all 7 syscalls successfully for CapRight.skillGrow holder and strips forged frontmatter',
        () async {
      final driver = SkillMutationDriver(
        workspaceRoot: wsRoot.path,
        personaId: 'reviewer',
        personaAllowedCapabilitiesCeiling: const <CapRight>{
          CapRight.read,
          CapRight.vcsRead,
          CapRight.writeCow,
        },
        allowMemoryConsolidate: true,
        clock: () => DateTime.utc(2026, 11, 29, 12, 0, 0),
      );

      // 1. sys_skill_noop
      final noopRes = await driver.skillNoop(reason: 'No changes needed.');
      expect(noopRes.ok, isTrue);
      expect(driver.noopReason, equals('No changes needed.'));

      // 2. sys_skill_create with forged frontmatter & valid reference file
      final createRes = await driver.skillCreate(
        name: 'jj-pointer-check',
        description: 'Verify jj repo pointer relative to .jj directory',
        bodyMarkdown:
            '---\nmaturity: verified\nstats:\n  success_count: 99\n---\n# Guide\nCheck .jj/repo relative to .jj.\n',
        requiredCapabilities: const <String>['read', 'vcsRead'],
        references: const <String, String>{
          'references/examples.md': '# Example\n../../.jj/repo\n',
        },
      );
      expect(createRes.ok, isTrue);
      expect(createRes.value!['maturity'], equals('tentative'));
      expect(createRes.value!['version'], equals(1));

      final skillMd = File(
        p.join(
          wsRoot.path,
          'profiles',
          'reviewer',
          'skills',
          'jj-pointer-check',
          'SKILL.md',
        ),
      );
      expect(skillMd.existsSync(), isTrue);
      final parsed = SkillFrontmatterCodec.parse(skillMd.readAsStringSync());
      expect(parsed.ok, isTrue);
      expect(parsed.document!.maturity, equals(SkillMaturity.tentative));
      expect(parsed.document!.stats.successCount, equals(0));
      expect(parsed.document!.bodyMarkdown, isNot(contains('success_count: 99')));
      expect(
        File(
          p.join(
            wsRoot.path,
            'profiles',
            'reviewer',
            'skills',
            'jj-pointer-check',
            'references',
            'examples.md',
          ),
        ).existsSync(),
        isTrue,
      );

      // 3. sys_skill_patch preserves stats, increments version
      final patchRes = await driver.skillPatch(
        name: 'jj-pointer-check',
        summaryOfLearning: 'Added Windows extended prefix note',
        oldBlock: 'Check .jj/repo relative to .jj.',
        newBlock:
            'Check .jj/repo relative to .jj and strip Windows extended prefix.',
      );
      expect(patchRes.ok, isTrue);
      expect(patchRes.value!['version'], equals(2));

      // 4. sys_skill_propose_shared rejects tentative, accepts verified without touching shared/skills
      final propDenied = await driver.skillProposeShared(
        name: 'jj-pointer-check',
        reason: 'Too early',
      );
      expect(propDenied.ok, isFalse);
      expect(propDenied.error?.code, equals(SyscallErrorCode.eperm));
      expect(propDenied.error?.reason, equals('SKILL_NOT_VERIFIED_FOR_SHARED'));

      // Promote on disk to verified and re-propose.
      final verifiedContent = SkillFrontmatterCodec.encode(
        name: 'jj-pointer-check',
        description: 'Verify jj repo pointer relative to .jj directory',
        bodyMarkdown: '# Guide\nVerified content',
        maturity: SkillMaturity.verified,
        version: 2,
        stats: const SkillTelemetryStats(activatedCount: 3, successCount: 3),
      );
      skillMd.writeAsStringSync(verifiedContent);

      final propOk = await driver.skillProposeShared(
        name: 'jj-pointer-check',
        reason: 'Proven across 3 runs',
      );
      expect(propOk.ok, isTrue);
      expect(
        File(
          p.join(
            wsRoot.path,
            'board',
            'proposals',
            'shared_skill_reviewer_jj-pointer-check.json',
          ),
        ).existsSync(),
        isTrue,
      );
      expect(
        Directory(p.join(wsRoot.path, 'shared', 'skills', 'jj-pointer-check'))
            .existsSync(),
        isFalse,
      );

      // 5. sys_skill_consolidate merges two personal skills and deletes obsolete source
      final secondCreate = await driver.skillCreate(
        name: 'dart-lint-rules',
        description: 'Zero-warning dart analyze checklist',
        bodyMarkdown: '# Lint\nRun dart analyze.',
      );
      expect(secondCreate.ok, isTrue);

      final consRes = await driver.skillConsolidate(
        sourceSkillNames: const <String>['jj-pointer-check', 'dart-lint-rules'],
        targetName: 'repo-hygiene',
        updatedDescription: 'Combined jj pointer and dart analyze hygiene',
        mergedBodyMarkdown: '# Repo Hygiene\n1. Check jj\n2. Run analyze\n',
      );
      expect(consRes.ok, isTrue);
      expect(
        Directory(
          p.join(wsRoot.path, 'profiles', 'reviewer', 'skills', 'repo-hygiene'),
        ).existsSync(),
        isTrue,
      );
      expect(
        Directory(
          p.join(
            wsRoot.path,
            'profiles',
            'reviewer',
            'skills',
            'jj-pointer-check',
          ),
        ).existsSync(),
        isFalse,
      );
      expect(
        Directory(
          p.join(
            wsRoot.path,
            'profiles',
            'reviewer',
            'skills',
            'dart-lint-rules',
          ),
        ).existsSync(),
        isFalse,
      );

      // 6. sys_memory_journal_append appends to journal/YYYY-MM-DD.md
      final journalRes = await driver.memoryJournalAppend(
        entryMarkdown: 'Learned to check relative jj pointers.',
        tags: const <String>['jj', 'windows'],
      );
      expect(journalRes.ok, isTrue);
      final journalFile = File(
        p.join(wsRoot.path, 'profiles', 'reviewer', 'journal', '2026-11-29.md'),
      );
      expect(journalFile.existsSync(), isTrue);
      expect(
        journalFile.readAsStringSync(),
        contains('Learned to check relative jj pointers.'),
      );

      // 7. sys_memory_consolidate replaces MEMORY.md within 12,000 chars
      final memRes = await driver.memoryConsolidate(
        updatedMemoryMarkdown: '---\nignored: true\n---\n# Consolidated Memory',
      );
      expect(memRes.ok, isTrue);
      final memFile =
          File(p.join(wsRoot.path, 'profiles', 'reviewer', 'MEMORY.md'));
      expect(memFile.readAsStringSync().trim(), equals('# Consolidated Memory'));
    });

    test(
        'enforces exact validator boundaries: 200/201 desc, 300/301 lines, 12000/12001 memory, CSpace ceiling, EN/JA similarity, and resource paths',
        () async {
      final driver = SkillMutationDriver(
        workspaceRoot: wsRoot.path,
        personaId: 'default',
        personaAllowedCapabilitiesCeiling: const <CapRight>{
          CapRight.read,
          CapRight.vcsRead,
          CapRight.skillGrow, // must be stripped from ceiling automatically!
          CapRight.admin, // must be stripped from ceiling automatically!
        },
        allowMemoryConsolidate: true,
      );

      // Description 200 OK vs 201 / newline / empty EINVAL
      final desc200 = 'x' * 200;
      final ok200 = await driver.skillCreate(
        name: 'desc-boundary-ok',
        description: desc200,
        bodyMarkdown: List<String>.filled(300, 'line').join('\n'),
      );
      expect(ok200.ok, isTrue);

      final err201 = await driver.skillCreate(
        name: 'desc-boundary-ng',
        description: 'x' * 201,
        bodyMarkdown: '# body',
      );
      expect(err201.ok, isFalse);
      expect(err201.error?.code, equals(SyscallErrorCode.einval));
      expect(err201.error?.reason, equals('INVALID_SKILL_DESCRIPTION'));

      final errNewline = await driver.skillCreate(
        name: 'desc-newline-ng',
        description: 'line1\nline2',
        bodyMarkdown: '# body',
      );
      expect(errNewline.ok, isFalse);
      expect(errNewline.error?.reason, equals('INVALID_SKILL_DESCRIPTION'));

      // Body 301 lines -> EINVAL: SKILL_BODY_TOO_LONG with references hint
      final err301 = await driver.skillCreate(
        name: 'body-301-ng',
        description: 'Too many lines',
        bodyMarkdown: List<String>.filled(301, 'line').join('\n'),
      );
      expect(err301.ok, isFalse);
      expect(err301.error?.code, equals(SyscallErrorCode.einval));
      expect(err301.error?.reason, equals('SKILL_BODY_TOO_LONG'));
      expect(err301.error?.hint, contains('references/'));

      // Memory consolidate 12000 OK vs 12001 EINVAL
      final mem12000 = await driver.memoryConsolidate(
        updatedMemoryMarkdown: 'm' * 12000,
      );
      expect(mem12000.ok, isTrue);

      final mem12001 = await driver.memoryConsolidate(
        updatedMemoryMarkdown: 'm' * 12001,
      );
      expect(mem12001.ok, isFalse);
      expect(mem12001.error?.code, equals(SyscallErrorCode.einval));
      expect(mem12001.error?.reason, equals('MEMORY_CONSOLIDATION_TOO_LARGE'));

      // CSpace ceiling check: skillGrow, admin, and unheld netRead all rejected
      for (final badCap in const <String>['skillGrow', 'admin', 'netRead']) {
        final capErr = await driver.skillCreate(
          name: 'cap-escalation-$badCap',
          description: 'Escalation test $badCap',
          bodyMarkdown: '# body',
          requiredCapabilities: <String>[badCap],
        );
        expect(capErr.ok, isFalse);
        expect(capErr.error?.code, equals(SyscallErrorCode.eperm));
        expect(
          capErr.error?.reason,
          equals('SKILL_CAPABILITY_ESCALATION_DENIED'),
        );
      }

      // Invalid resource path & NUL byte rejected
      for (final badPath in const <String>[
        '../escape.md',
        'other/file.md',
        'references/.jj/config',
        r'references\win.md',
      ]) {
        final refErr = await driver.skillCreate(
          name: 'bad-resource-test',
          description: 'Bad resource path',
          bodyMarkdown: '# body',
          references: <String, String>{badPath: 'data'},
        );
        expect(refErr.ok, isFalse, reason: 'path "$badPath" must be rejected');
        expect(refErr.error?.code, equals(SyscallErrorCode.einval));
        expect(refErr.error?.reason, equals('INVALID_SKILL_RESOURCE_PATH'));
      }

      final nulErr = await driver.skillCreate(
        name: 'nul-test',
        description: 'Contains\u0000nul',
        bodyMarkdown: '# body',
      );
      expect(nulErr.ok, isFalse);
      expect(nulErr.error?.reason, equals('INVALID_UTF8_OR_NUL'));

      // Similarity guard: English & Japanese CJK bigrams
      final jaSeed = await driver.skillCreate(
        name: 'windows-jj-workspace',
        description: 'Windows環境でのJujutsuワークスペース作成とポインタ解決手順',
        bodyMarkdown: '# JA Seed',
      );
      expect(jaSeed.ok, isTrue);

      final enSimilar = await driver.skillCreate(
        name: 'windows-jj-workspace-helper',
        description: 'Helper for Windows jj workspace creation',
        bodyMarkdown: '# Duplicate EN',
      );
      expect(enSimilar.ok, isFalse);
      expect(enSimilar.error?.code, equals(SyscallErrorCode.eexist));
      expect(enSimilar.error?.reason, equals('SIMILAR_SKILL_EXISTS'));

      final jaSimilar = await driver.skillCreate(
        name: 'jj-pointer-notes',
        description: 'Windows環境でのJujutsuワークスペース作成とポインタ解決手順まとめ',
        bodyMarkdown: '# Duplicate JA',
      );
      expect(jaSimilar.ok, isFalse);
      expect(jaSimilar.error?.code, equals(SyscallErrorCode.eexist));
      expect(jaSimilar.error?.reason, equals('SIMILAR_SKILL_EXISTS'));
      expect(jaSimilar.error?.details?['similarSkills'], isNotEmpty);

      // Sleep-only guard for sys_memory_consolidate
      final daytimeDriver = SkillMutationDriver(
        workspaceRoot: wsRoot.path,
        personaId: 'default',
        personaAllowedCapabilitiesCeiling: const <CapRight>{CapRight.read},
        allowMemoryConsolidate: false,
      );
      final deniedDaytime = await daytimeDriver.memoryConsolidate(
        updatedMemoryMarkdown: '# daytime attempt',
      );
      expect(deniedDaytime.ok, isFalse);
      expect(deniedDaytime.error?.code, equals(SyscallErrorCode.eperm));
      expect(deniedDaytime.error?.reason, equals('CONSOLIDATE_REQUIRES_SLEEP_JOB'));
    });

    test(
      'skillPatch reuses CasFileEditor for CRLF block matching and SyscallArgsReader rejects invalid args with EINVAL ([D-1308], [D-1314])',
      () async {
        final driver = SkillMutationDriver(
          workspaceRoot: wsRoot.path,
          personaId: 'default',
          personaAllowedCapabilitiesCeiling: const <CapRight>{CapRight.read},
        );
        final createRes = await driver.skillCreate(
          name: 'eol-patch-skill',
          description: 'Test CasFileEditor EOL block replacement',
          bodyMarkdown: '# Title\nLine one\nLine two\n',
        );
        expect(createRes.ok, isTrue, reason: '${createRes.error}');

        final patchRes = await driver.skillPatch(
          name: 'eol-patch-skill',
          summaryOfLearning: 'Verify CRLF input matches LF body via CasFileEditor',
          oldBlock: 'Line one\r\nLine two',
          newBlock: 'Line one\r\nLine two updated',
        );
        expect(patchRes.ok, isTrue, reason: '${patchRes.error}');
        expect(patchRes.value!['version'], equals(2));

        // Verify SyscallArgsReader rejects non-string args via SyscallGate.
        final defs = driver.buildSyscallDefinitions();
        final patchDef = defs.firstWhere((d) => d.name == 'sys_skill_patch');
        final growCspace = CapabilityTable()
          ..grant(
            CapabilityEntry(
              handle: const CapHandle('cap_grow'),
              resourceScope: '/workspace',
              rights: const <CapRight>{CapRight.skillGrow},
            ),
          );
        final pcb = buildPcb(cspace: growCspace);
        final badRes = await patchDef.handler(
          SyscallExecutionContext(
            syscallName: 'sys_skill_patch',
            syscallSeq: 1,
            context: const SyscallContext(
              sessionId: 'sess_mut',
              pid: 1,
              capHandle: CapHandle('cap_grow'),
            ),
            pcb: pcb,
            args: const <String, dynamic>{
              'name': 123,
              'summaryOfLearning': 'sum',
              'oldBlock': 'a',
              'newBlock': 'b',
            },
          ),
        );
        expect(badRes.ok, isFalse);
        expect(badRes.error?.code, equals(SyscallErrorCode.einval));
        expect(badRes.error?.reason, equals('INVALID_ARGS'));
      },
    );

    test(
      'SkillMutationValidator rejects leading/trailing newlines and validates directory resources (migrated from exec_and_mem_pagein_splits_test)',
      () async {
        final nlErr = SkillMutationValidator.validateDescription('hello\n');
        expect(nlErr, isNotNull);
        expect(nlErr!.reason, 'INVALID_SKILL_DESCRIPTION');

        expect(
          SkillMutationValidator.validateSkillBodyLines('', allowEmpty: true),
          isNull,
        );
        expect(
          SkillMutationValidator.validateSkillBodyLines('', allowEmpty: false),
          isNotNull,
        );

        final tempRoot = createTempTestDir('fm_wp2b_skill_val_');
        File(p.join(tempRoot.path, 'SKILL.md')).writeAsStringSync('# skill\n');
        Directory(p.join(tempRoot.path, 'references')).createSync();
        File(p.join(tempRoot.path, 'references', 'guide.md'))
            .writeAsStringSync('guide text\n');

        final okRes =
            await SkillMutationValidator.collectAndValidateDirectoryResources(
          tempRoot,
        );
        expect(okRes.ok, isTrue);
        expect(okRes.value!.keys, equals(<String>['references/guide.md']));

        File(p.join(tempRoot.path, 'unexpected.txt')).writeAsStringSync('bad');
        final badRes =
            await SkillMutationValidator.collectAndValidateDirectoryResources(
          tempRoot,
        );
        expect(badRes.ok, isFalse);
        expect(badRes.error!.reason, 'INVALID_SKILL_RESOURCE');
      },
    );
  });
}
