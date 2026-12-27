import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void _initJjRepo(String dirPath) => initJjRepoAt(dirPath);

void main() {
  group('ModelResolver 7-stage precedence & policy enforcement ([D-1501])', () {
    test('resolves all 7 layers in strict precedence, keeps turnOverride non-persistent, and supports clearSessionModel', () {
      final resolver = ModelResolver(
        cliExplicitModel: 'local-ollama/cli-model',
        personaPreferredModel: 'local-ollama/persona-pref',
        personaFallbackModel: 'local-ollama/persona-fallback',
        startupFallbackModel: 'local-ollama/daemon-default',
      );

      // Layer 3: personaPreferredModel beats cliExplicitModel
      final r3 = resolver.resolveDetailed();
      expect(r3.ok, isTrue);
      expect(r3.value!.model.canonicalId, equals('local-ollama/persona-pref'));
      expect(r3.value!.layer, equals(ModelResolutionLayer.personaPreferredModel));

      // Layer 2: sessionSelected beats personaPreferredModel
      expect(resolver.setSessionModel('local-ollama/session-model').ok, isTrue);
      final r2 = resolver.resolveDetailed();
      expect(r2.ok, isTrue);
      expect(r2.value!.model.canonicalId, equals('local-ollama/session-model'));
      expect(r2.value!.layer, equals(ModelResolutionLayer.sessionSelected));

      // Layer 1: turnOverride beats sessionSelected without mutating state
      final r1 = resolver.resolveDetailed(turnOverride: 'local-ollama/turn-only');
      expect(r1.ok, isTrue);
      expect(r1.value!.model.canonicalId, equals('local-ollama/turn-only'));
      expect(r1.value!.layer, equals(ModelResolutionLayer.turnOverride));
      expect(
        resolver.resolveDetailed().value!.model.canonicalId,
        equals('local-ollama/session-model'),
      );

      // clearSessionModel() reverts Layer 2 back to Persona layer (Layer 3)
      resolver.clearSessionModel();
      expect(resolver.sessionSelectedModel, isNull);
      final rReverted = resolver.resolveDetailed();
      expect(rReverted.ok, isTrue);
      expect(
        rReverted.value!.model.canonicalId,
        equals('local-ollama/persona-pref'),
      );
      expect(
        rReverted.value!.layer,
        equals(ModelResolutionLayer.personaPreferredModel),
      );

      // Layer 4: standalone personaFallbackModel (when personaPreferredModel is null) beats cliExplicitModel
      final r4 = ModelResolver(
        personaFallbackModel: 'local-ollama/persona-fallback',
        cliExplicitModel: 'local-ollama/cli-model',
        startupFallbackModel: 'local-ollama/daemon-default',
      ).resolveDetailed();
      expect(r4.ok, isTrue);
      expect(r4.value!.model.canonicalId, equals('local-ollama/persona-fallback'));
      expect(r4.value!.layer, equals(ModelResolutionLayer.personaFallbackModel));

      // Layer 5: cliExplicitModel when Persona layers (3..4) are absent (e.g. Mode A)
      final modeAResolver = ModelResolver(
        cliExplicitModel: 'local-ollama/cli-model',
        startupFallbackModel: 'local-ollama/daemon-default',
      );
      final r5 = modeAResolver.resolveDetailed();
      expect(r5.ok, isTrue);
      expect(r5.value!.model.canonicalId, equals('local-ollama/cli-model'));
      expect(r5.value!.layer, equals(ModelResolutionLayer.cliExplicitModel));

      // Mode A sessionSelected beats cliExplicitModel and reverts on clearSessionModel
      expect(modeAResolver.setSessionModel('local-ollama/mode-a-gui').ok, isTrue);
      expect(
        modeAResolver.resolveDetailed().value!.model.canonicalId,
        equals('local-ollama/mode-a-gui'),
      );
      modeAResolver.clearSessionModel();
      expect(
        modeAResolver.resolveDetailed().value!.model.canonicalId,
        equals('local-ollama/cli-model'),
      );

      // Layer 6: startupFallbackModel when layers 1..5 are absent
      final r6 = ModelResolver(
        startupFallbackModel: 'local-ollama/daemon-default',
      ).resolveDetailed();
      expect(r6.ok, isTrue);
      expect(r6.value!.model.canonicalId, equals('local-ollama/daemon-default'));
      expect(r6.value!.layer, equals(ModelResolutionLayer.startupFallbackModel));

      // Layer 7: defaultModelId when all layers are absent
      final r7 = ModelResolver().resolveDetailed();
      expect(r7.ok, isTrue);
      expect(r7.value!.model.canonicalId, equals(ModelResolver.stage1DefaultModelId));
      expect(r7.value!.layer, equals(ModelResolutionLayer.defaultModel));
    });

    test(
      'personaPreferredModel rejected by ModelPolicy uses explicit personaFallbackModel only, '
      'never silently downgrades to cliExplicitModel/startupFallbackModel/default, and returns EINVAL: MODEL_NOT_ALLOWED_BY_POLICY',
      () {
        SyscallError? validator(ModelIdentifier model) {
          if (model.provider == LlmProviderId.openRouter) {
            return const SyscallError(
              code: SyscallErrorCode.einval,
              reason: 'PROVIDER_DISABLED',
              message: 'openrouter disabled',
            );
          }
          return null;
        }

        // Case 1: valid explicit personaFallbackModel succeeds even when cliExplicitModel is present
        final withFallback = ModelResolver(
          personaPreferredModel: 'openrouter/anthropic/claude-sonnet-4',
          personaFallbackModel: 'local-ollama/gemma4:12b',
          cliExplicitModel: 'local-ollama/should-not-use-cli',
          startupFallbackModel: 'local-ollama/should-not-use',
          modelValidator: validator,
        ).resolveDetailed();
        expect(withFallback.ok, isTrue);
        expect(
          withFallback.value!.model.canonicalId,
          equals('local-ollama/gemma4:12b'),
        );
        expect(
          withFallback.value!.layer,
          equals(ModelResolutionLayer.personaFallbackModel),
        );

        // Case 2: no fallbackModel -> EINVAL: MODEL_NOT_ALLOWED_BY_POLICY (NO silent downgrade to CLI/default!)
        final noFallback = ModelResolver(
          personaPreferredModel: 'openrouter/anthropic/claude-sonnet-4',
          cliExplicitModel: 'local-ollama/should-not-use-cli',
          startupFallbackModel: 'local-ollama/should-not-use',
          modelValidator: validator,
        ).resolveDetailed();
        expect(noFallback.ok, isFalse);
        expect(noFallback.error!.code, equals(SyscallErrorCode.einval));
        expect(noFallback.error!.reason, equals('MODEL_NOT_ALLOWED_BY_POLICY'));

        // Case 3: invalid fallbackModel -> EINVAL: MODEL_NOT_ALLOWED_BY_POLICY
        final badFallback = ModelResolver(
          personaPreferredModel: 'openrouter/anthropic/claude-sonnet-4',
          personaFallbackModel: 'openrouter/openai/gpt-4o',
          cliExplicitModel: 'local-ollama/should-not-use-cli',
          startupFallbackModel: 'local-ollama/should-not-use',
          modelValidator: validator,
        ).resolveDetailed();
        expect(badFallback.ok, isFalse);
        expect(badFallback.error!.code, equals(SyscallErrorCode.einval));
        expect(badFallback.error!.reason, equals('MODEL_NOT_ALLOWED_BY_POLICY'));

        // Case 4: standalone personaFallbackModel rejected by policy -> fails closed without downgrading to CLI/default
        final standaloneBlockedFallback = ModelResolver(
          personaFallbackModel: 'openrouter/openai/gpt-4o',
          cliExplicitModel: 'local-ollama/should-not-use-cli',
          startupFallbackModel: 'local-ollama/should-not-use',
          modelValidator: validator,
        ).resolveDetailed();
        expect(standaloneBlockedFallback.ok, isFalse);
        expect(
          standaloneBlockedFallback.error!.code,
          equals(SyscallErrorCode.einval),
        );
        expect(
          standaloneBlockedFallback.error!.reason,
          equals('PROVIDER_DISABLED'),
        );
      },
    );
  });

  group('ContextInspectionService offline zero-HTTP diagnostics ([D-807], TA-05)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_inspect_');
    });

    tearDown(() => safeDeleteDir(tempRoot));

    test('providerMinCacheTokens matches static provider threshold table', () {
      expect(
        ContextInspectionService.providerMinCacheTokens(
          ModelIdentifier.parse('local-ollama/gemma4:12b').value!,
        ),
        equals(0),
      );
      expect(
        ContextInspectionService.providerMinCacheTokens(
          ModelIdentifier.parse('openai/gpt-4o').value!,
        ),
        equals(1024),
      );
      expect(
        ContextInspectionService.providerMinCacheTokens(
          ModelIdentifier.parse('gemini/gemini-2.5-pro').value!,
        ),
        equals(2048),
      );
      expect(
        ContextInspectionService.providerMinCacheTokens(
          ModelIdentifier.parse('gemini/gemini-2.5-flash').value!,
        ),
        equals(1024),
      );
      expect(
        ContextInspectionService.providerMinCacheTokens(
          ModelIdentifier.parse('openrouter/anthropic/claude-3.5-haiku').value!,
        ),
        equals(2048),
      );
      expect(
        ContextInspectionService.providerMinCacheTokens(
          ModelIdentifier.parse('openrouter/anthropic/claude-sonnet-4').value!,
        ),
        equals(1024),
      );
    });

    test(
      'inspects Mode B derived workspace (no AGENTS.md misread) and Mode C external repo '
      '(5-tier skills, DUPLICATE_SHADOWED, hiddenByCapabilities, modelResolution, cacheEligibility)',
      () {
        final botHome = p.join(tempRoot.path, 'bot_home');
        final extRepo = p.join(tempRoot.path, 'ext_repo');
        _initJjRepo(botHome);
        _initJjRepo(extRepo);

        File(p.join(botHome, 'WORKSPACE.md')).writeAsStringSync('# Common conventions\n');
        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Default Bot Soul\n');
        File(p.join(botHome, 'AGENTS.md')).writeAsStringSync('# Default Bot Role\n');

        // Sub-persona "architect"
        final archDir = Directory(p.join(botHome, 'profiles', 'architect'))
          ..createSync(recursive: true);
        File(p.join(archDir.path, 'profile.yaml')).writeAsStringSync(
          'displayName: System Architect\npreferredModel: local-ollama/arch-model\n',
        );
        File(p.join(archDir.path, 'SOUL.md')).writeAsStringSync('# Architect Soul\n');
        File(p.join(archDir.path, 'AGENTS.md')).writeAsStringSync('# Architect Role\n');

        // Shared skill + shadowed project skill + restricted netRead skill
        final sharedSkillDir =
            Directory(p.join(botHome, 'shared', 'skills', 'safe-jj'))
              ..createSync(recursive: true);
        File(p.join(sharedSkillDir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: safe-jj\ndescription: Shared safe jj\n---\n# Shared\n',
        );

        final projectShadowDir =
            Directory(p.join(extRepo, '.agents', 'skills', 'safe-jj'))
              ..createSync(recursive: true);
        File(p.join(projectShadowDir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: safe-jj\ndescription: Project shadowed\n---\n# Shadowed\n',
        );

        final netSkillDir =
            Directory(p.join(extRepo, '.agents', 'skills', 'admin-only'))
              ..createSync(recursive: true);
        File(p.join(netSkillDir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: admin-only\ndescription: Needs admin\nrequired_capabilities:\n  - admin\n---\n# Admin\n',
        );

        File(p.join(extRepo, 'AGENTS.md')).writeAsStringSync('# External Project Rules\n');

        // Derived jj workspace from botHome
        final wsParent = Directory(p.join(botHome, '.agent_os', 'ws'))
          ..createSync(recursive: true);
        final derivedWs = p.join(wsParent.path, 'card_01');
        final wsAdd = Process.runSync(
          'jj',
          <String>['workspace', 'add', '--no-colocate', derivedWs],
          workingDirectory: botHome,
          environment: JjDriver.buildNonInteractiveEnvironment(),
        );
        expect(wsAdd.exitCode, equals(0), reason: 'jj workspace add: ${wsAdd.stderr}');

        const service = ContextInspectionService();

        // 1. Derived workspace -> isTargetDerivedFromAgentHome: true, project_rules NOT included
        final derivedRes = service.inspect(
          ContextInspectionRequest(
            cwd: derivedWs,
            agentHomeDir: botHome,
            personaId: 'architect',
          ),
        );
        expect(derivedRes.ok, isTrue, reason: '${derivedRes.error}');
        final derivedJson = derivedRes.value!.toJson();
        final derivedRoots =
            derivedJson['executionRoots'] as Map<String, dynamic>;
        expect(derivedRoots['isTargetDerivedFromAgentHome'], isTrue);
        final derivedSlots =
            (derivedJson['slots'] as List<dynamic>).cast<Map<String, dynamic>>();
        final derivedProjectRules = derivedSlots.firstWhere(
          (s) => s['slotId'] == 'project_rules',
        );
        expect(derivedProjectRules['included'], isFalse);

        // 2. External repo -> isTargetDerivedFromAgentHome: false, project_rules included, skills & model resolved
        final extRes = service.inspect(
          ContextInspectionRequest(
            cwd: extRepo,
            agentHomeDir: botHome,
            personaId: 'architect',
          ),
        );
        expect(extRes.ok, isTrue, reason: '${extRes.error}');
        final extJson = extRes.value!.toJson();
        final extRoots = extJson['executionRoots'] as Map<String, dynamic>;
        expect(extRoots['mode'], equals('mode_c'));
        expect(extRoots['isTargetDerivedFromAgentHome'], isFalse);

        final extSlots =
            (extJson['slots'] as List<dynamic>).cast<Map<String, dynamic>>();
        final extProjectRules = extSlots.firstWhere(
          (s) => s['slotId'] == 'project_rules',
        );
        expect(extProjectRules['included'], isTrue);

        final skillsSection = extJson['skills'] as Map<String, dynamic>;
        final accessible =
            (skillsSection['accessible'] as List<dynamic>).cast<Map<String, dynamic>>();
        expect(accessible.map((s) => s['name']), contains('safe-jj'));
        expect(accessible.map((s) => s['name']), isNot(contains('admin-only')));

        final hidden = (skillsSection['hiddenByCapabilities'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(hidden.map((s) => s['name']), contains('admin-only'));

        final skipped = (skillsSection['skipped'] as List<dynamic>)
            .cast<Map<String, dynamic>>();
        expect(
          skipped.any((s) => s['reason'] == 'DUPLICATE_SHADOWED'),
          isTrue,
        );

        final modelRes = extJson['modelResolution'] as Map<String, dynamic>;
        expect(modelRes['effectiveModel'], equals('local-ollama/arch-model'));
        expect(modelRes['selectedLayer'], equals('persona_preferred_model'));

        final cacheElig = extJson['cacheEligibility'] as Map<String, dynamic>;
        expect(cacheElig['estimatedSegment0TotalTokens'], greaterThan(0));
        expect(cacheElig['providerMinCacheTokens'], equals(0));
        expect(cacheElig['meetsMinCacheThreshold'], isTrue);

        // 3. Unknown persona -> ENOENT
        final missingPersona = service.inspect(
          ContextInspectionRequest(
            cwd: extRepo,
            agentHomeDir: botHome,
            personaId: 'nonexistent',
          ),
        );
        expect(missingPersona.ok, isFalse);
        expect(missingPersona.error!.code, equals(SyscallErrorCode.enoent));
        expect(missingPersona.error!.reason, equals('PERSONA_NOT_FOUND'));
      },
    );

    test(
      '[D-1302] Drift #4 resolved: Stage 1 CapRight.memManage and Mode A structured stop '
      'schemas/tokens match KernelBootstrap.create 1-for-1',
      () {
        final repoDir = p.join(tempRoot.path, 'drift4_repo');
        _initJjRepo(repoDir);

        // Add a skill requiring CapRight.memManage to prove Stage 1 visibility matches.
        final memSkillDir = Directory(
          p.join(repoDir, '.agent_os', 'skills', 'memory-helper'),
        )..createSync(recursive: true);
        File(p.join(memSkillDir.path, 'SKILL.md')).writeAsStringSync('''---
name: memory-helper
description: Helps manage paged memory
required_capabilities:
  - memManage
---
# Memory Helper
Use sys_mem_pagein carefully.
''');

        const service = ContextInspectionService();
        const estimator = TokenEstimator();

        // 1. Stage 1 parity (CapRight.memManage granted on both KernelBootstrap and ContextInspectionService).
        final stage1Boot = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repoDir,
            enableStage2Multiprocess: false,
            enableStage3Team: false,
          ),
        );
        addTearDown(stage1Boot.dispose);

        final stage1InspectRes = service.inspect(
          ContextInspectionRequest(
            cwd: repoDir,
            stage: 1,
          ),
        );
        expect(stage1InspectRes.ok, isTrue, reason: '${stage1InspectRes.error}');
        final stage1Inspect = stage1InspectRes.value!;

        expect(
          stage1Boot.pcb.cspace.allRights,
          contains(CapRight.memManage),
        );
        expect(
          stage1Inspect.effectiveCspace!.allRights,
          equals(stage1Boot.pcb.cspace.allRights),
        );
        expect(
          stage1Inspect.accessibleSkills.map((s) => s['name']),
          contains('memory-helper'),
        );
        expect(stage1Inspect.hiddenByCapabilities, isEmpty);

        final stage1BootTools = stage1Boot.pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toList(growable: false);
        final stage1InspectTools = stage1Inspect.leadToolSchemas
            .map((t) => t.name)
            .toList(growable: false);
        expect(stage1InspectTools, equals(stage1BootTools));

        final stage1BootTotalTokens = estimator.estimateSystemSegmentTokens(
          stage1Boot.pcb.memory.systemSegment.pinned,
        );
        expect(
          stage1Inspect.estimatedSegment0TotalTokens,
          equals(stage1BootTotalTokens),
        );

        // 2. Mode A structured stop disabled (default) -> 1-token & tool schema parity.
        final modeADefaultBoot = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repoDir,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
            enableStructuredStopSyscalls: false,
          ),
        );
        addTearDown(modeADefaultBoot.dispose);

        final modeADefaultInspectRes = service.inspect(
          ContextInspectionRequest(
            cwd: repoDir,
            stage: 3,
            enableStructuredStopSyscalls: false,
          ),
        );
        expect(
          modeADefaultInspectRes.ok,
          isTrue,
          reason: '${modeADefaultInspectRes.error}',
        );
        final modeADefaultInspect = modeADefaultInspectRes.value!;
        final modeADefaultBootTools = modeADefaultBoot
            .pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toList(growable: false);
        final modeADefaultInspectTools = modeADefaultInspect.leadToolSchemas
            .map((t) => t.name)
            .toList(growable: false);
        expect(modeADefaultInspectTools, equals(modeADefaultBootTools));
        expect(modeADefaultInspectTools, isNot(contains(sysRequestInputName)));
        expect(modeADefaultInspectTools, isNot(contains(sysReportBlockedName)));
        expect(
          modeADefaultInspect.estimatedSegment0TotalTokens,
          equals(
            estimator.estimateSystemSegmentTokens(
              modeADefaultBoot.pcb.memory.systemSegment.pinned,
            ),
          ),
        );

        // 3. Mode A structured stop enabled -> 1-token & tool schema parity (sys_request_input / sys_report_blocked).
        final modeAStopBoot = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: repoDir,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
            enableStructuredStopSyscalls: true,
          ),
        );
        addTearDown(modeAStopBoot.dispose);

        final modeAStopInspectRes = service.inspect(
          ContextInspectionRequest(
            cwd: repoDir,
            stage: 3,
            enableStructuredStopSyscalls: true,
          ),
        );
        expect(
          modeAStopInspectRes.ok,
          isTrue,
          reason: '${modeAStopInspectRes.error}',
        );
        final modeAStopInspect = modeAStopInspectRes.value!;
        final modeAStopBootTools = modeAStopBoot
            .pcb.memory.systemSegment.pinned.tools
            .map((t) => t.name)
            .toList(growable: false);
        final modeAStopInspectTools = modeAStopInspect.leadToolSchemas
            .map((t) => t.name)
            .toList(growable: false);
        expect(modeAStopInspectTools, equals(modeAStopBootTools));
        expect(modeAStopInspectTools, contains(sysRequestInputName));
        expect(modeAStopInspectTools, contains(sysReportBlockedName));
        expect(
          modeAStopInspect.estimatedSegment0TotalTokens,
          equals(
            estimator.estimateSystemSegmentTokens(
              modeAStopBoot.pcb.memory.systemSegment.pinned,
            ),
          ),
        );
        expect(
          modeAStopInspect.estimatedToolSchemaTokens,
          greaterThan(modeADefaultInspect.estimatedToolSchemaTokens),
        );
      },
    );

    test(
      '[D-3102] inspectBootstrap forwards KernelBootstrap skillsDirs and skillsDirEnv '
      'to match offline inspect() skillSearchRoots with Tier 1 CLI root first',
      () {
        final botHome = p.join(tempRoot.path, 'd3102_bot_home');
        final extRepo = p.join(tempRoot.path, 'd3102_ext_repo');
        final cliSkillsDir = p.join(tempRoot.path, 'd3102_cli_skills');
        final envSkillsDir = p.join(tempRoot.path, 'd3102_env_skills');
        _initJjRepo(botHome);
        _initJjRepo(extRepo);
        Directory(cliSkillsDir).createSync(recursive: true);
        Directory(envSkillsDir).createSync(recursive: true);

        File(p.join(botHome, 'SOUL.md')).writeAsStringSync('# Soul\n');
        File(p.join(botHome, 'AGENTS.md')).writeAsStringSync('# Agents\n');

        final cliSkillDir = Directory(p.join(cliSkillsDir, 'cli-priority'))
          ..createSync(recursive: true);
        File(p.join(cliSkillDir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: cli-priority\ndescription: Tier 1 CLI skill\n---\n# CLI\n',
        );

        final envSkillDir = Directory(p.join(envSkillsDir, 'env-priority'))
          ..createSync(recursive: true);
        File(p.join(envSkillDir.path, 'SKILL.md')).writeAsStringSync(
          '---\nname: env-priority\ndescription: Tier 2 ENV skill\n---\n# ENV\n',
        );

        const service = ContextInspectionService();

        final bootstrap = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: extRepo,
            agentHomeDir: botHome,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
            skillsDirs: <String>[cliSkillsDir],
            skillsDirEnv: envSkillsDir,
          ),
        );
        addTearDown(bootstrap.dispose);

        expect(bootstrap.skillsDirs, equals(<String>[cliSkillsDir]));
        expect(bootstrap.skillsDirEnv, equals(envSkillsDir));

        final liveRes = service.inspectBootstrap(bootstrap);
        expect(liveRes.ok, isTrue, reason: '${liveRes.error}');
        final liveReport = liveRes.value!;

        final offlineRes = service.inspect(
          ContextInspectionRequest(
            cwd: extRepo,
            agentHomeDir: botHome,
            stage: 3,
            skillsDirs: <String>[cliSkillsDir],
            skillsDirEnv: envSkillsDir,
          ),
        );
        expect(offlineRes.ok, isTrue, reason: '${offlineRes.error}');
        final offlineReport = offlineRes.value!;

        expect(
          liveReport.skillSearchRoots,
          equals(offlineReport.skillSearchRoots),
        );
        expect(
          liveReport.skillSearchRoots.first,
          equals(p.normalize(p.absolute(cliSkillsDir))),
        );
        expect(
          liveReport.skillSearchRoots[1],
          equals(p.normalize(p.absolute(envSkillsDir))),
        );
        expect(
          liveReport.accessibleSkills.map((s) => s['name']),
          containsAll(<String>['cli-priority', 'env-priority']),
        );

        // Also verify optional `environment` parameter on inspectBootstrap when skillsDirEnv is null.
        final bootstrapNoEnv = KernelBootstrap.create(
          KernelBootstrapConfig(
            workspaceHostRoot: extRepo,
            agentHomeDir: botHome,
            enableStage2Multiprocess: true,
            enableStage3Team: true,
            skillsDirs: <String>[cliSkillsDir],
          ),
        );
        addTearDown(bootstrapNoEnv.dispose);
        expect(bootstrapNoEnv.skillsDirEnv, isNull);

        final envMap = <String, String>{
          'AGENT_OS_SKILLS_DIR': envSkillsDir,
        };
        final liveEnvRes = service.inspectBootstrap(
          bootstrapNoEnv,
          environment: envMap,
        );
        expect(liveEnvRes.ok, isTrue, reason: '${liveEnvRes.error}');
        final offlineEnvRes = service.inspect(
          ContextInspectionRequest(
            cwd: extRepo,
            agentHomeDir: botHome,
            stage: 3,
            skillsDirs: <String>[cliSkillsDir],
            environment: envMap,
          ),
        );
        expect(offlineEnvRes.ok, isTrue, reason: '${offlineEnvRes.error}');
        expect(
          liveEnvRes.value!.skillSearchRoots,
          equals(offlineEnvRes.value!.skillSearchRoots),
        );
        expect(
          liveEnvRes.value!.skillSearchRoots.first,
          equals(p.normalize(p.absolute(cliSkillsDir))),
        );
        expect(
          liveEnvRes.value!.skillSearchRoots[1],
          equals(p.normalize(p.absolute(envSkillsDir))),
        );
      },
    );
  });
}
