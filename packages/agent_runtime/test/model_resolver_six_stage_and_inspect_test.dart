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

void main() {
  group('ModelResolver 6-stage precedence & policy enforcement ([D-807])', () {
    test('resolves all 6 layers in strict precedence and keeps turnOverride non-persistent', () {
      final resolver = ModelResolver(
        cliExplicitModel: 'local-ollama/cli-model',
        personaPreferredModel: 'local-ollama/persona-pref',
        personaFallbackModel: 'local-ollama/persona-fallback',
        startupFallbackModel: 'local-ollama/daemon-default',
      );

      // Layer 3: cliExplicitModel beats personaPreferredModel
      final r3 = resolver.resolveDetailed();
      expect(r3.ok, isTrue);
      expect(r3.value!.model.canonicalId, equals('local-ollama/cli-model'));
      expect(r3.value!.layer, equals(ModelResolutionLayer.cliExplicitModel));

      // Layer 2: sessionSelected beats cliExplicitModel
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

      // Layer 4: personaPreferredModel when layers 1..3 are absent
      final r4 = ModelResolver(
        personaPreferredModel: 'local-ollama/persona-pref',
        startupFallbackModel: 'local-ollama/daemon-default',
      ).resolveDetailed();
      expect(r4.ok, isTrue);
      expect(r4.value!.model.canonicalId, equals('local-ollama/persona-pref'));
      expect(r4.value!.layer, equals(ModelResolutionLayer.personaPreferredModel));

      // Layer 5: startupFallbackModel when layers 1..4 are absent
      final r5 = ModelResolver(
        startupFallbackModel: 'local-ollama/daemon-default',
      ).resolveDetailed();
      expect(r5.ok, isTrue);
      expect(r5.value!.model.canonicalId, equals('local-ollama/daemon-default'));
      expect(r5.value!.layer, equals(ModelResolutionLayer.startupFallbackModel));

      // Layer 6: defaultModelId when all layers are absent
      final r6 = ModelResolver().resolveDetailed();
      expect(r6.ok, isTrue);
      expect(r6.value!.model.canonicalId, equals(ModelResolver.stage1DefaultModelId));
      expect(r6.value!.layer, equals(ModelResolutionLayer.defaultModel));
    });

    test(
      'personaPreferredModel rejected by ModelPolicy uses explicit personaFallbackModel only, '
      'never silently downgrades to startupFallbackModel/default, and returns EINVAL: MODEL_NOT_ALLOWED_BY_POLICY',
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

        // Case 1: valid explicit personaFallbackModel succeeds
        final withFallback = ModelResolver(
          personaPreferredModel: 'openrouter/anthropic/claude-sonnet-4',
          personaFallbackModel: 'local-ollama/gemma4:12b',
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

        // Case 2: no fallbackModel -> EINVAL: MODEL_NOT_ALLOWED_BY_POLICY (NO silent downgrade!)
        final noFallback = ModelResolver(
          personaPreferredModel: 'openrouter/anthropic/claude-sonnet-4',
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
          startupFallbackModel: 'local-ollama/should-not-use',
          modelValidator: validator,
        ).resolveDetailed();
        expect(badFallback.ok, isFalse);
        expect(badFallback.error!.code, equals(SyscallErrorCode.einval));
        expect(badFallback.error!.reason, equals('MODEL_NOT_ALLOWED_BY_POLICY'));
      },
    );
  });

  group('ContextInspectionService offline zero-HTTP diagnostics ([D-807], TA-05)', () {
    late Directory tempRoot;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('fm_wp4_inspect_');
    });

    tearDown(() {
      if (tempRoot.existsSync()) {
        tempRoot.deleteSync(recursive: true);
      }
    });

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
  });
}
