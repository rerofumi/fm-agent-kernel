import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<void> _initJjRepo(Directory dir) async {
  final res = await Process.run(
    'jj',
    const <String>['git', 'init', '--colocate'],
    workingDirectory: dir.path,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError('jj git init failed: ${res.stderr}');
  }
}

void main() {
  group('5-tier SkillDirectoryLoader, CSpace filter & Run-local snapshot [D-806]',
      () {
    late Directory tempRoot;
    late Directory botHome;
    late Directory subPersonaDir;
    late Directory externalRepo;
    late Directory cliDir;
    late Directory envDir;

    void writeSkill(
      String rootDir,
      String dirName,
      String content,
    ) {
      final d = Directory(p.join(rootDir, dirName))..createSync(recursive: true);
      File(p.join(d.path, 'SKILL.md')).writeAsStringSync(content);
    }

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_skills_');
      botHome = Directory(p.join(tempRoot.path, 'bot_home'))
        ..createSync(recursive: true);
      subPersonaDir = Directory(p.join(botHome.path, 'profiles', 'reviewer'))
        ..createSync(recursive: true);
      externalRepo = Directory(p.join(tempRoot.path, 'external_repo'))
        ..createSync(recursive: true);
      cliDir = Directory(p.join(tempRoot.path, 'cli_skills'))
        ..createSync(recursive: true);
      envDir = Directory(p.join(tempRoot.path, 'env_skills'))
        ..createSync(recursive: true);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
        'enforces 5-tier First-Win priority, hides root ./skills from sub-persona, and gates tier 5 on !isTargetDerivedFromAgentHome',
        () {
      // Root persona skill (must NOT be inherited by Mode C sub-persona).
      writeSkill(
        p.join(botHome.path, 'skills'),
        'root-only',
        '---\nname: root-only\ndescription: Default bot skill\n---\n# Root\n',
      );
      // Sub-persona skill.
      writeSkill(
        p.join(subPersonaDir.path, 'skills'),
        'shared-name',
        '---\nname: shared-name\ndescription: From persona\nmaturity: tentative\nversion: 2\n---\n# Persona\n',
      );
      writeSkill(
        p.join(subPersonaDir.path, 'skills'),
        'persona-only',
        '---\nname: persona-only\ndescription: Reviewer personal skill\n---\n# Reviewer\n',
      );
      // Shared skill (shadowed for shared-name, visible for shared-only).
      writeSkill(
        p.join(botHome.path, 'shared', 'skills'),
        'shared-name',
        '---\nname: shared-name\ndescription: From shared (shadowed)\n---\n# Shared\n',
      );
      writeSkill(
        p.join(botHome.path, 'shared', 'skills'),
        'shared-only',
        '---\nname: shared-only\ndescription: Team shared skill\n---\n# Shared Only\n',
      );
      // External repo tier 5a & 5b skills.
      writeSkill(
        p.join(externalRepo.path, '.agents', 'skills'),
        'proj-skill',
        '---\nname: proj-skill\ndescription: From .agents/skills\n---\n# Proj A\n',
      );
      writeSkill(
        p.join(externalRepo.path, '.agent_os', 'skills'),
        'proj-skill',
        '---\nname: proj-skill\ndescription: From .agent_os/skills (shadowed)\n---\n# Proj B\n',
      );
      writeSkill(
        p.join(externalRepo.path, '.agent_os', 'skills'),
        'proj-b-only',
        '---\nname: proj-b-only\ndescription: Only in .agent_os/skills\n---\n# Proj B Only\n',
      );
      // CLI override beats everything.
      writeSkill(
        cliDir.path,
        'shared-only',
        '---\nname: shared-only\ndescription: CLI override\n---\n# CLI\n',
      );
      // ENV override.
      writeSkill(
        envDir.path,
        'env-only',
        '---\nname: env-only\ndescription: ENV override\n---\n# ENV\n',
      );

      final loader = SkillDirectoryLoader(onWarning: (_) {});
      final modeCExternal = ExecutionRoots(
        agentHomeDir: botHome.path,
        personaId: 'reviewer',
        personaDir: subPersonaDir.path,
        targetWorkspaceDir: externalRepo.path,
        isTargetDerivedFromAgentHome: false,
      );

      final reg = loader.loadForExecutionRoots(
        executionRoots: modeCExternal,
        cliSkillsDirs: <String>[cliDir.path],
        envSkillsDir: envDir.path,
      );

      expect(reg.lookup('root-only'), isNull);
      expect(reg.lookup('shared-only')?.description, equals('CLI override'));
      expect(reg.lookup('shared-only')?.scope, equals(SkillScope.override));
      expect(reg.lookup('env-only')?.scope, equals(SkillScope.override));
      expect(reg.lookup('shared-name')?.description, equals('From persona'));
      expect(reg.lookup('shared-name')?.scope, equals(SkillScope.persona));
      expect(reg.lookup('shared-name')?.maturity, equals(SkillMaturity.tentative));
      expect(reg.lookup('shared-name')?.version, equals(2));
      expect(reg.lookup('persona-only')?.scope, equals(SkillScope.persona));
      expect(reg.lookup('proj-skill')?.description, equals('From .agents/skills'));
      expect(reg.lookup('proj-skill')?.scope, equals(SkillScope.project));
      expect(reg.lookup('proj-b-only')?.scope, equals(SkillScope.project));
      expect(
        reg.skipped.where((s) => s.reason == 'DUPLICATE_SHADOWED').length,
        greaterThanOrEqualTo(3),
      );

      // When target is derived from agentHomeDir, tier 5 (.agents/skills & .agent_os/skills) MUST NOT be scanned.
      writeSkill(
        p.join(botHome.path, '.agents', 'skills'),
        'bot-home-agents-skill',
        '---\nname: bot-home-agents-skill\ndescription: Must be ignored when derived\n---\n# Ignored\n',
      );
      final modeCDerived = ExecutionRoots(
        agentHomeDir: botHome.path,
        personaId: 'reviewer',
        personaDir: subPersonaDir.path,
        targetWorkspaceDir: botHome.path,
        isTargetDerivedFromAgentHome: true,
      );
      final derivedReg = loader.loadForExecutionRoots(
        executionRoots: modeCDerived,
      );
      expect(derivedReg.lookup('bot-home-agents-skill'), isNull);
      expect(derivedReg.lookup('root-only'), isNull);
      expect(derivedReg.lookup('persona-only'), isNotNull);
      expect(derivedReg.lookup('shared-only'), isNotNull);
    });

    test(
        'enforces CSpace capability filtering consistently across catalog, sys_skill_list, sys_skill_read, and /skills readLines',
        () async {
      writeSkill(
        p.join(botHome.path, 'skills'),
        'public-skill',
        '---\nname: public-skill\ndescription: Read only skill\n---\n# Public\n',
      );
      writeSkill(
        p.join(botHome.path, 'skills'),
        'net-skill',
        '---\nname: net-skill\ndescription: Needs netRead\nrequired_capabilities:\n  - netRead\n---\n# Net\n',
      );

      final loader = SkillDirectoryLoader(onWarning: (_) {});
      final roots = ExecutionRoots(
        agentHomeDir: botHome.path,
        personaId: 'default',
        personaDir: botHome.path,
        targetWorkspaceDir: botHome.path,
        isTargetDerivedFromAgentHome: true,
      );
      final reg = loader.loadForExecutionRoots(executionRoots: roots);
      final ns = VfsNamespace(
        workspaceHostRoot: botHome.path,
        skillsMount: reg,
      );

      final noNetCspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_no_net'),
            rights: const <CapRight>{CapRight.read},
            resourceScope: 'workspace',
          ),
        ],
      );
      final withNetCspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_with_net'),
            rights: const <CapRight>{CapRight.read, CapRight.netRead},
            resourceScope: 'workspace',
          ),
        ],
      );

      // 1. Catalog / listAccessibleBy
      expect(
        reg.listAccessibleBy(noNetCspace, ns).map((s) => s.name),
        equals(<String>['public-skill']),
      );
      expect(
        reg.listAccessibleBy(withNetCspace, ns).map((s) => s.name),
        containsAll(<String>['public-skill', 'net-skill']),
      );

      // 2. sys_skill_list
      const skillDriver = SkillSyscallDriver();
      final listNoNet = await skillDriver.listSkills(
        cspace: noNetCspace,
        namespace: ns,
      );
      expect(listNoNet.ok, isTrue);
      expect(
        (listNoNet.value!['skills'] as List).map((e) => (e as Map)['name']),
        equals(<String>['public-skill']),
      );

      // 3. sys_skill_read denied with EPERM: SKILL_CAPABILITY_DENIED
      final readDenied = await skillDriver.readSkill(
        name: 'net-skill',
        cspace: noNetCspace,
        namespace: ns,
      );
      expect(readDenied.ok, isFalse);
      expect(readDenied.error?.code, equals(SyscallErrorCode.eperm));
      expect(readDenied.error?.reason, equals('SKILL_CAPABILITY_DENIED'));

      // 4. HostFsDriver.readLines on /skills/net-skill/SKILL.md also denied
      final fsDriver = HostFsDriver(namespace: ns);
      final fsDenied = await fsDriver.readLines(
        path: '/skills/net-skill/SKILL.md',
        cspace: noNetCspace,
      );
      expect(fsDenied.ok, isFalse);
      expect(fsDenied.error?.code, equals(SyscallErrorCode.eperm));
      expect(fsDenied.error?.reason, equals('SKILL_CAPABILITY_DENIED'));
    });

    test(
        'maintains Run-local snapshotContent/sha256 invariance and sys_mem_pagein support even when host SKILL.md is edited or deleted mid-run',
        () async {
      final skillFile =
          File(p.join(botHome.path, 'skills', 'snap-skill', 'SKILL.md'));
      skillFile.parent.createSync(recursive: true);
      const originalText =
          '---\nname: snap-skill\ndescription: Original v1\n---\n# Original Body\nLine 2\n';
      skillFile.writeAsStringSync(originalText);

      final loader = SkillDirectoryLoader(onWarning: (_) {});
      final roots = ExecutionRoots(
        agentHomeDir: botHome.path,
        personaId: 'default',
        personaDir: botHome.path,
        targetWorkspaceDir: botHome.path,
        isTargetDerivedFromAgentHome: true,
      );
      final reg = loader.loadForExecutionRoots(executionRoots: roots);
      final manifest = reg.lookup('snap-skill')!;
      expect(manifest.snapshotContent, equals(originalText));
      expect(manifest.snapshotSha256, isNotNull);

      final ns = VfsNamespace(
        workspaceHostRoot: botHome.path,
        skillsMount: reg,
      );
      final cspace = CapabilityTable(
        initialEntries: <CapabilityEntry>[
          CapabilityEntry(
            handle: const CapHandle('cap_snap'),
            rights: const <CapRight>{CapRight.read, CapRight.memManage},
            resourceScope: 'workspace',
          ),
        ],
      );
      final memory = VirtualContextMemory(
        sessionId: 'sess_snap',
        systemInstruction: PinnedSystemInstruction(
          instruction: 'sys',
          tools: const <SyscallToolSchema>[],
        ),
      );
      final pcb = ProcessControlBlock(
        pid: 1,
        name: 'lead',
        ring: ProtectionRing.ring2,
        cspace: cspace,
        quota: const ResourceQuota(),
        namespace: ns,
        memory: memory,
      );

      const skillDriver = SkillSyscallDriver();
      final firstRead = await skillDriver.readSkill(
        name: 'snap-skill',
        cspace: cspace,
        namespace: ns,
      );
      expect(firstRead.ok, isTrue);
      final firstSha = firstRead.value!['sha256'] as String;
      expect(firstRead.value!['content'], equals(originalText));

      // Register Clean Page for sys_skill_read.
      final cleanPage = memory.appendToolResultTurn(
        const CanonicalToolResultTurn(
          canonicalCallId: 'sc_0001',
          toolName: 'sys_skill_read',
          content: originalText,
        ),
        cleanSource: CleanPageSourceMeta(
          sourceKind: CleanSourceKind.skillFile,
          syscallName: 'sys_skill_read',
          replayArgs: const <String, dynamic>{'name': 'snap-skill'},
          virtualPath: '/skills/snap-skill/SKILL.md',
          readSha256: firstSha,
        ),
      );

      // Mutate and then delete host SKILL.md mid-run.
      skillFile.writeAsStringSync(
        '---\nname: snap-skill\ndescription: Modified v2\n---\n# Modified Body\n',
      );
      final readAfterEdit = await skillDriver.readSkill(
        name: 'snap-skill',
        cspace: cspace,
        namespace: ns,
      );
      expect(readAfterEdit.ok, isTrue);
      expect(readAfterEdit.value!['sha256'], equals(firstSha));
      expect(readAfterEdit.value!['content'], equals(originalText));

      skillFile.deleteSync();
      final readAfterDelete = await skillDriver.readSkill(
        name: 'snap-skill',
        cspace: cspace,
        namespace: ns,
      );
      expect(readAfterDelete.ok, isTrue);
      expect(readAfterDelete.value!['sha256'], equals(firstSha));
      expect(readAfterDelete.value!['content'], equals(originalText));

      // Freshness checker stays fresh against pinned snapshotSha256.
      final checker = WorkspacePageFreshnessChecker(namespace: ns);
      final freshnessMap = await checker.checkFreshnessForProcess(
        <ContextPage>[cleanPage],
        pcb: pcb,
      );
      expect(freshnessMap[cleanPage.pageId], equals(PageFreshnessStatus.fresh));

      // sys_mem_pagein restores clean_skill from pinned snapshot even after host deletion.
      final processTable = KernelProcessTable()..registerProcess(pcb);
      final redactor = SecretRedactor();
      final gate = SyscallGate(
        processTable: processTable,
        approvalGate: ApprovalGate(
          handler: PolicyApprovalHandler.alwaysAllow(),
        ),
        auditLogger: AuditLogger(
          workspaceHostRoot: botHome.path,
          sessionId: 'sess_snap',
          redactor: redactor,
        ),
        ioCapper: IoPayloadCapper(
          workspaceHostRoot: botHome.path,
        ),
        redactor: redactor,
      );
      gate.registerSyscall(
        buildMemPageinSyscallDefinition(
          hostFsDriver: HostFsDriver(namespace: ns),
          freshnessChecker: checker,
          skillSyscallDriver: skillDriver,
        ),
      );
      final pageinRes = await gate.invoke(
        const SyscallContext(
          sessionId: 'sess_snap',
          pid: 1,
          capHandle: CapHandle('cap_snap'),
        ),
        SyscallRequest(
          name: 'sys_mem_pagein',
          args: <String, dynamic>{'pageId': cleanPage.pageId},
        ),
      );
      expect(pageinRes.ok, isTrue);
      expect(pageinRes.value!['source'], equals('clean_skill'));
      expect(pageinRes.value!['syscallName'], equals('sys_skill_read'));
      expect(pageinRes.value!['wasStale'], isFalse);
      expect(pageinRes.value!['currentSha256'], equals(firstSha));
      expect(pageinRes.value!['content'], equals(originalText));
    });
  });

  group('SkillTelemetryUpdater & BootstrapCommitDriver [D-811], [D-812]', () {
    late Directory tempRoot;
    late Directory botHome;

    setUp(() async {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp3_jj_');
      botHome = Directory(p.join(tempRoot.path, 'bot_home'))
        ..createSync(recursive: true);
      await _initJjRepo(botHome);
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

    test(
        'SkillTelemetryUpdater promotes tentative -> verified at exact 3 successes & >=75% and commits [growth:<personaId>]',
        () async {
      final skillFile =
          File(p.join(botHome.path, 'skills', 'auto-promote', 'SKILL.md'));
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

      final jjDriver = JjDriver.forWorkspace(botHome.path);
      final updater = SkillTelemetryUpdater(
        jjDriver: jjDriver,
        clock: () => DateTime.utc(2026, 11, 29, 10, 0, 0),
      );

      // Run 1: success (1/1 -> tentative)
      var res = await updater.recordRunOutcome(
        agentHomeDir: botHome.path,
        personaId: 'default',
        activatedSkillNames: const <String>['auto-promote'],
        succeeded: true,
        originSessionId: 'sess_1',
      );
      expect(res.ok, isTrue);
      expect(res.value!.hasPromotions, isFalse);

      // Run 2: success (2/2 -> tentative)
      res = await updater.recordRunOutcome(
        agentHomeDir: botHome.path,
        personaId: 'default',
        activatedSkillNames: const <String>['auto-promote'],
        succeeded: true,
        originSessionId: 'sess_2',
      );
      expect(res.ok, isTrue);
      expect(res.value!.hasPromotions, isFalse);

      // Run 3: rework/failure (2/3 = 66.7% -> tentative)
      res = await updater.recordRunOutcome(
        agentHomeDir: botHome.path,
        personaId: 'default',
        activatedSkillNames: const <String>['auto-promote'],
        succeeded: false,
        originSessionId: 'sess_3',
      );
      expect(res.ok, isTrue);
      expect(res.value!.hasPromotions, isFalse);

      // Run 4: success (3/4 = 75.0% -> verified + [growth:default] promote commit!)
      res = await updater.recordRunOutcome(
        agentHomeDir: botHome.path,
        personaId: 'default',
        activatedSkillNames: const <String>['auto-promote'],
        succeeded: true,
        originSessionId: 'sess_4',
      );
      expect(res.ok, isTrue);
      expect(res.value!.hasPromotions, isTrue);
      expect(res.value!.promotedSkills, equals(<String>['auto-promote']));
      expect(res.value!.promotionChangeId, isNotNull);

      final parsed = SkillFrontmatterCodec.parse(skillFile.readAsStringSync());
      expect(parsed.ok, isTrue);
      expect(parsed.document!.maturity, equals(SkillMaturity.verified));
      expect(parsed.document!.stats.activatedCount, equals(4));
      expect(parsed.document!.stats.successCount, equals(3));
      expect(parsed.document!.stats.reworkCount, equals(1));

      final logRes = await jjDriver.log(
        revset: 'description(substring:"[growth:")',
        forceIgnoreWorkingCopy: true,
      );
      expect(logRes.ok, isTrue);
      final commits = logRes.value!['commits'] as List<dynamic>;
      expect(commits, isNotEmpty);
      expect(
        (commits.first as Map)['description'],
        contains('[growth:default] promote: auto-promote'),
      );
    });

    test(
        'BootstrapCommitDriver creates files + [genesis:default], rejects invalid content, sub-persona, and same-turn re-entry (TA-07)',
        () async {
      final jjDriver = JjDriver.forWorkspace(botHome.path);

      // Sub-persona rejected.
      final subDriver = BootstrapCommitDriver(
        agentHomeDir: botHome.path,
        personaId: 'reviewer',
        jjDriver: jjDriver,
      );
      final subRes = await subDriver.commitBootstrap(
        soulMarkdown: '# Soul',
        agentsMarkdown: '# Agents',
        memoryMarkdown: '# Memory',
      );
      expect(subRes.ok, isFalse);
      expect(subRes.error?.code, equals(SyscallErrorCode.eperm));
      expect(subRes.error?.reason, equals('BOOTSTRAP_ONLY_FOR_DEFAULT_PERSONA'));

      var committedCallbackFired = false;
      final driver = BootstrapCommitDriver(
        agentHomeDir: botHome.path,
        personaId: 'default',
        jjDriver: jjDriver,
        onCommitted: () => committedCallbackFired = true,
      );

      // Empty or oversized rejected without creating any files.
      final emptyRes = await driver.commitBootstrap(
        soulMarkdown: '   ',
        agentsMarkdown: '# Agents',
        memoryMarkdown: '# Memory',
      );
      expect(emptyRes.ok, isFalse);
      expect(emptyRes.error?.code, equals(SyscallErrorCode.einval));
      expect(emptyRes.error?.reason, equals('INVALID_BOOTSTRAP_CONTENT'));
      expect(File(p.join(botHome.path, 'SOUL.md')).existsSync(), isFalse);

      final tooLongRes = await driver.commitBootstrap(
        soulMarkdown: 'a' * 8001,
        agentsMarkdown: '# Agents',
        memoryMarkdown: '# Memory',
      );
      expect(tooLongRes.ok, isFalse);
      expect(tooLongRes.error?.code, equals(SyscallErrorCode.einval));
      expect(File(p.join(botHome.path, 'SOUL.md')).existsSync(), isFalse);

      // Valid commit succeeds.
      final okRes = await driver.commitBootstrap(
        soulMarkdown: '# Partner Bot Soul',
        agentsMarkdown: '# Partner Bot Role',
        memoryMarkdown: '# Initial Memory',
        workspaceMarkdown: '# Conventions',
      );
      expect(okRes.ok, isTrue);
      expect(committedCallbackFired, isTrue);
      expect(driver.isCommitted, isTrue);
      expect(File(p.join(botHome.path, 'SOUL.md')).existsSync(), isTrue);
      expect(File(p.join(botHome.path, 'AGENTS.md')).existsSync(), isTrue);
      expect(File(p.join(botHome.path, 'MEMORY.md')).existsSync(), isTrue);
      expect(File(p.join(botHome.path, 'WORKSPACE.md')).existsSync(), isTrue);

      final logRes = await jjDriver.log(
        revset: 'description(substring:"[genesis:")',
        forceIgnoreWorkingCopy: true,
      );
      expect(logRes.ok, isTrue);
      final commits = logRes.value!['commits'] as List<dynamic>;
      expect(commits, isNotEmpty);
      expect(
        ((commits.first as Map)['description'] as String).trim(),
        equals('[genesis:default] Initialize partner bot persona'),
      );

      // Same-turn 2nd invocation rejected (TA-07).
      final reentryRes = await driver.commitBootstrap(
        soulMarkdown: '# Overwrite attempt',
        agentsMarkdown: '# Agents',
        memoryMarkdown: '# Memory',
      );
      expect(reentryRes.ok, isFalse);
      expect(reentryRes.error?.code, equals(SyscallErrorCode.eperm));
      expect(reentryRes.error?.reason, equals('BOOTSTRAP_ALREADY_COMPLETED'));
      expect(reentryRes.error?.recoverable, isFalse);
    });
  });
}
