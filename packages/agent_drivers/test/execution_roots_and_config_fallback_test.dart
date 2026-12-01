import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

Future<void> _runJj(String cwd, List<String> args) async {
  final res = await Process.run(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: cwd,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    fail(
      'jj ${args.join(' ')} failed (exit=${res.exitCode}): '
      'stdout=${res.stdout} stderr=${res.stderr}',
    );
  }
}

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('fm_wp2_roots_test_');
  });

  tearDown(() {
    if (tempRoot.existsSync()) {
      tempRoot.deleteSync(recursive: true);
    }
  });

  group('JjRepositoryIdentity & ExecutionRootsResolver ([D-802])', () {
    test('resolves Mode A, Mode B, Mode C, derived workspaces, and external repo accurately', () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_home'))..createSync();
      final extRepo = Directory(p.join(tempRoot.path, 'ext_repo'))..createSync();
      await _runJj(botHome.path, <String>['git', 'init', '--colocate']);
      await _runJj(extRepo.path, <String>['git', 'init', '--colocate']);

      // Prepare sub-persona directory and bot/ext AGENTS.md.
      final subPersonaDir = Directory(p.join(botHome.path, 'profiles', 'implementer'))
        ..createSync(recursive: true);
      File(p.join(botHome.path, 'AGENTS.md')).writeAsStringSync('# Bot Default Role');
      File(p.join(subPersonaDir.path, 'AGENTS.md')).writeAsStringSync('# Implementer Role');
      File(p.join(extRepo.path, 'AGENTS.md')).writeAsStringSync('# External Project Rules');

      // Pre-create .agent_os/ws parent directory before `jj workspace add --no-colocate`.
      final wsParent = Directory(p.join(botHome.path, '.agent_os', 'ws'))
        ..createSync(recursive: true);
      final nestedWs = p.join(wsParent.path, 'card_01');
      final siblingWs = p.join(tempRoot.path, 'sibling_bot_ws');

      await _runJj(botHome.path, <String>[
        'workspace',
        'add',
        '--no-colocate',
        nestedWs,
        '--name',
        'ws-card-01',
      ]);
      await _runJj(botHome.path, <String>[
        'workspace',
        'add',
        '--no-colocate',
        siblingWs,
        '--name',
        'ws-sibling-01',
      ]);

      // Verify JjRepositoryIdentity on main, nested derived, sibling derived, and external repo.
      final mainId = JjRepositoryIdentity.tryResolve(botHome.path);
      final nestedId = JjRepositoryIdentity.tryResolve(nestedWs);
      final siblingId = JjRepositoryIdentity.tryResolve(siblingWs);
      final extId = JjRepositoryIdentity.tryResolve(extRepo.path);

      expect(mainId.ok, isTrue);
      expect(mainId.value!.isSecondaryWorkspace, isFalse);
      expect(nestedId.ok, isTrue);
      expect(nestedId.value!.isSecondaryWorkspace, isTrue);
      expect(siblingId.ok, isTrue);
      expect(siblingId.value!.isSecondaryWorkspace, isTrue);
      expect(extId.ok, isTrue);

      expect(nestedId.value!.canonicalStoreKey, equals(mainId.value!.canonicalStoreKey));
      expect(siblingId.value!.canonicalStoreKey, equals(mainId.value!.canonicalStoreKey));
      expect(extId.value!.canonicalStoreKey, isNot(equals(mainId.value!.canonicalStoreKey)));

      // Mode A
      final modeARes = ExecutionRootsResolver.resolve(cwd: extRepo.path);
      expect(modeARes.ok, isTrue);
      expect(modeARes.value!.mode, equals(ExecutionMode.modeA));
      expect(modeARes.value!.isBotMode, isFalse);
      expect(modeARes.value!.isTargetDerivedFromAgentHome, isFalse);
      expect(modeARes.value!.stateRootDir, equals(modeARes.value!.targetWorkspaceDir));

      // Mode B (cwd omitted -> defaults to agentHomeDir)
      final modeBRes = ExecutionRootsResolver.resolve(agentHomeDir: botHome.path);
      expect(modeBRes.ok, isTrue);
      expect(modeBRes.value!.mode, equals(ExecutionMode.modeB));
      expect(modeBRes.value!.personaId, equals('default'));
      expect(modeBRes.value!.isTargetDerivedFromAgentHome, isTrue);

      // Mode C on nested derived workspace -> isTargetDerivedFromAgentHome == true, project_rules skipped
      final modeCNested = ExecutionRootsResolver.resolve(
        agentHomeDir: botHome.path,
        personaId: 'implementer',
        cwd: nestedWs,
      );
      expect(modeCNested.ok, isTrue);
      expect(modeCNested.value!.mode, equals(ExecutionMode.modeC));
      expect(modeCNested.value!.isTargetDerivedFromAgentHome, isTrue);

      // Mode C on sibling derived workspace -> isTargetDerivedFromAgentHome == true, project_rules skipped
      final modeCSibling = ExecutionRootsResolver.resolve(
        agentHomeDir: botHome.path,
        personaId: 'implementer',
        cwd: siblingWs,
      );
      expect(modeCSibling.ok, isTrue);
      expect(modeCSibling.value!.isTargetDerivedFromAgentHome, isTrue);

      // Mode C on external repo -> isTargetDerivedFromAgentHome == false, project_rules loaded
      final modeCExt = ExecutionRootsResolver.resolve(
        agentHomeDir: botHome.path,
        personaId: 'implementer',
        cwd: extRepo.path,
      );
      expect(modeCExt.ok, isTrue);
      expect(modeCExt.value!.isTargetDerivedFromAgentHome, isFalse);
      expect(modeCExt.value!.stateRootDir, equals(modeCExt.value!.agentHomeDir));

      const projectRulesLoader = ProjectRulesLoader();
      expect(projectRulesLoader.load(modeCNested.value!).content, isNull);
      expect(projectRulesLoader.load(modeCSibling.value!).content, isNull);
      final extRules = projectRulesLoader.load(modeCExt.value!);
      expect(extRules.content, contains('External Project Rules'));
      expect(extRules.sourcePath, isNotNull);
    });

    test('fails closed on invalid paths, non-jj dirs, invalid personaId, and corrupted/cyclic pointers', () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_home'))..createSync();
      await _runJj(botHome.path, <String>['git', 'init', '--colocate']);

      // Relative path
      final relRes = ExecutionRootsResolver.resolve(cwd: 'relative/path');
      expect(relRes.ok, isFalse);
      expect(relRes.error!.code, equals(SyscallErrorCode.einval));
      expect(relRes.error!.reason, equals('RELATIVE_PATH_NOT_ALLOWED'));

      // Non-existent / non-jj dir
      final nonJjDir = Directory(p.join(tempRoot.path, 'plain_dir'))..createSync();
      final nonJjRes = ExecutionRootsResolver.resolve(cwd: nonJjDir.path);
      expect(nonJjRes.ok, isFalse);
      expect(nonJjRes.error!.code, equals(SyscallErrorCode.einval));
      expect(nonJjRes.error!.reason, equals('NOT_A_JJ_REPO'));

      // Persona without agentHomeDir
      final noHomeRes = ExecutionRootsResolver.resolve(
        cwd: botHome.path,
        personaId: 'reviewer',
      );
      expect(noHomeRes.ok, isFalse);
      expect(noHomeRes.error!.reason, equals('PERSONA_REQUIRES_AGENT_HOME'));

      // Invalid personaId
      final badIdRes = ExecutionRootsResolver.resolve(
        agentHomeDir: botHome.path,
        personaId: '../escape',
      );
      expect(badIdRes.ok, isFalse);
      expect(badIdRes.error!.reason, equals('INVALID_PERSONA_ID'));

      // Missing persona directory
      final missingPersonaRes = ExecutionRootsResolver.resolve(
        agentHomeDir: botHome.path,
        personaId: 'nonexistent',
      );
      expect(missingPersonaRes.ok, isFalse);
      expect(missingPersonaRes.error!.code, equals(SyscallErrorCode.enoent));
      expect(missingPersonaRes.error!.reason, equals('PERSONA_NOT_FOUND'));

      // Missing .jj/repo target -> JJ_REPO_STORE_NOT_FOUND
      final brokenMissing = Directory(p.join(tempRoot.path, 'broken_missing'))..createSync();
      Directory(p.join(brokenMissing.path, '.jj')).createSync();
      File(p.join(brokenMissing.path, '.jj', 'repo'))
          .writeAsStringSync('../../does_not_exist/.jj/repo');
      final missingStoreRes = JjRepositoryIdentity.tryResolve(brokenMissing.path);
      expect(missingStoreRes.ok, isFalse);
      expect(missingStoreRes.error!.code, equals(SyscallErrorCode.enoent));
      expect(missingStoreRes.error!.reason, equals('JJ_REPO_STORE_NOT_FOUND'));

      // Empty / NUL pointer -> CORRUPTED_JJ_REPO_POINTER
      final brokenEmpty = Directory(p.join(tempRoot.path, 'broken_empty'))..createSync();
      Directory(p.join(brokenEmpty.path, '.jj')).createSync();
      File(p.join(brokenEmpty.path, '.jj', 'repo')).writeAsBytesSync(<int>[0, 1, 2]);
      final corruptRes = JjRepositoryIdentity.tryResolve(brokenEmpty.path);
      expect(corruptRes.ok, isFalse);
      expect(corruptRes.error!.code, equals(SyscallErrorCode.einval));
      expect(corruptRes.error!.reason, equals('CORRUPTED_JJ_REPO_POINTER'));

      // Missing store/ inside .jj/repo dir -> INVALID_JJ_REPO_STORE
      final noStoreDir = Directory(p.join(tempRoot.path, 'no_store'))..createSync();
      Directory(p.join(noStoreDir.path, '.jj', 'repo')).createSync(recursive: true);
      final invalidStoreRes = JjRepositoryIdentity.tryResolve(noStoreDir.path);
      expect(invalidStoreRes.ok, isFalse);
      expect(invalidStoreRes.error!.reason, equals('INVALID_JJ_REPO_STORE'));

      // Self-referencing cycle -> JJ_REPO_POINTER_CYCLE
      final cycleWs = Directory(p.join(tempRoot.path, 'cycle_ws'))..createSync();
      Directory(p.join(cycleWs.path, '.jj')).createSync();
      File(p.join(cycleWs.path, '.jj', 'repo')).writeAsStringSync('repo');
      final cycleRes = JjRepositoryIdentity.tryResolve(cycleWs.path);
      expect(cycleRes.ok, isFalse);
      expect(cycleRes.error!.code, equals(SyscallErrorCode.eio));
      expect(cycleRes.error!.reason, equals('JJ_REPO_POINTER_CYCLE'));

      // Depth exceeded (> 4 hops) -> JJ_REPO_POINTER_DEPTH_EXCEEDED
      final chainDir = Directory(p.join(tempRoot.path, 'chain'))..createSync();
      final hop5 = File(p.join(chainDir.path, 'hop5'))
        ..writeAsStringSync(p.join(botHome.path, '.jj', 'repo'));
      final hop4 = File(p.join(chainDir.path, 'hop4'))..writeAsStringSync(hop5.path);
      final hop3 = File(p.join(chainDir.path, 'hop3'))..writeAsStringSync(hop4.path);
      final hop2 = File(p.join(chainDir.path, 'hop2'))..writeAsStringSync(hop3.path);
      final hop1 = File(p.join(chainDir.path, 'hop1'))..writeAsStringSync(hop2.path);
      final deepWs = Directory(p.join(tempRoot.path, 'deep_ws'))..createSync();
      Directory(p.join(deepWs.path, '.jj')).createSync();
      File(p.join(deepWs.path, '.jj', 'repo')).writeAsStringSync(hop1.path);
      final depthRes = JjRepositoryIdentity.tryResolve(deepWs.path);
      expect(depthRes.ok, isFalse);
      expect(depthRes.error!.code, equals(SyscallErrorCode.eio));
      expect(depthRes.error!.reason, equals('JJ_REPO_POINTER_DEPTH_EXCEEDED'));

      // Windows extended-length prefix \\?\ in pointer file resolves identically
      if (Platform.isWindows) {
        final extPrefixWs = Directory(p.join(tempRoot.path, 'ext_prefix_ws'))
          ..createSync();
        Directory(p.join(extPrefixWs.path, '.jj')).createSync();
        final rawRepoPath = p.normalize(p.join(botHome.path, '.jj', 'repo'));
        File(p.join(extPrefixWs.path, '.jj', 'repo'))
            .writeAsStringSync('\\\\?\\$rawRepoPath\r\n');
        final extPrefixRes = JjRepositoryIdentity.tryResolve(extPrefixWs.path);
        final mainRes = JjRepositoryIdentity.tryResolve(botHome.path);
        expect(extPrefixRes.ok, isTrue);
        expect(
          extPrefixRes.value!.canonicalStoreKey,
          equals(mainRes.value!.canonicalStoreKey),
        );
      }
    });
  });

  group('PersonaContextLoader first-win extraction & Fail-Closed ([D-805])', () {
    test('extracts profile.yaml > AGENTS.md > SOUL.md first-win with snake_case & camelCase', () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_home'))..createSync();
      await _runJj(botHome.path, <String>['git', 'init', '--colocate']);

      File(p.join(botHome.path, 'WORKSPACE.md')).writeAsStringSync('Workspace common');
      File(p.join(botHome.path, 'profile.yaml')).writeAsStringSync('''
display_name: Lead Bot
preferredModel: openrouter/anthropic/claude-sonnet-4
''');
      File(p.join(botHome.path, 'AGENTS.md')).writeAsStringSync('''
---
displayName: Should Not Override
fallback_model: local-ollama/gemma4:12b
temperature: 0.3
---
Role body here.
''');
      File(p.join(botHome.path, 'SOUL.md')).writeAsStringSync('''
---
temperature: 1.5
writable_subpaths:
  - /workspace/lib
---
Soul body here.
''');
      File(p.join(botHome.path, 'MEMORY.md')).writeAsStringSync('Episodic note');

      final roots = ExecutionRootsResolver.resolve(agentHomeDir: botHome.path).value!;
      final res = const PersonaContextLoader().load(roots);
      expect(res.ok, isTrue);
      final bundle = res.value!;
      expect(bundle.hasSoulMd, isTrue);
      expect(bundle.manifest!.displayName, equals('Lead Bot'));
      expect(bundle.manifest!.preferredModel, equals('openrouter/anthropic/claude-sonnet-4'));
      expect(bundle.manifest!.fallbackModel, equals('local-ollama/gemma4:12b'));
      expect(bundle.manifest!.temperature, equals(0.3));
      expect(bundle.manifest!.writableSubpaths, equals(<String>['/workspace/lib']));
      expect(bundle.manifest!.fieldSources, equals(<String, String>{
        'displayName': 'profile.yaml',
        'preferredModel': 'profile.yaml',
        'fallbackModel': 'AGENTS.md',
        'temperature': 'AGENTS.md',
        'writableSubpaths': 'SOUL.md',
      }));
      expect(bundle.workspaceCommon.content, equals('Workspace common'));
      expect(bundle.episodicMemory.content, equals('Episodic note'));
    });

    test('rejects invalid YAML, unterminated Frontmatter, and out-of-range temperature', () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_bad'))..createSync();
      await _runJj(botHome.path, <String>['git', 'init', '--colocate']);
      final roots = ExecutionRootsResolver.resolve(agentHomeDir: botHome.path).value!;

      // Invalid YAML syntax in profile.yaml
      File(p.join(botHome.path, 'profile.yaml')).writeAsStringSync('displayName: [unclosed');
      final badYaml = const PersonaContextLoader().load(roots);
      expect(badYaml.ok, isFalse);
      expect(badYaml.error!.code, equals(SyscallErrorCode.einval));
      expect(badYaml.error!.reason, equals('INVALID_PERSONA_MANIFEST'));

      // Out-of-range temperature
      File(p.join(botHome.path, 'profile.yaml')).writeAsStringSync('temperature: 2.5');
      final badTemp = const PersonaContextLoader().load(roots);
      expect(badTemp.ok, isFalse);
      expect(badTemp.error!.reason, equals('INVALID_PERSONA_MANIFEST'));

      // Unterminated Frontmatter in SOUL.md
      File(p.join(botHome.path, 'profile.yaml')).deleteSync();
      File(p.join(botHome.path, 'SOUL.md')).writeAsStringSync('---\ndisplayName: Broken\nNo closing fence');
      final badFm = const PersonaContextLoader().load(roots);
      expect(badFm.ok, isFalse);
      expect(badFm.error!.reason, equals('INVALID_PERSONA_MANIFEST'));
    });

    test('extracts preferredReasoningEffort (camelCase/snake_case) first-win, supports explicit "default" suppression, and fails closed on invalid values [D-1006]', () async {
      final botHome = Directory(p.join(tempRoot.path, 'bot_effort'))..createSync();
      await _runJj(botHome.path, <String>['git', 'init', '--colocate']);
      final roots = ExecutionRootsResolver.resolve(agentHomeDir: botHome.path).value!;

      // 1. profile.yaml (snake_case) beats AGENTS.md and SOUL.md
      File(p.join(botHome.path, 'profile.yaml')).writeAsStringSync(
        'preferred_reasoning_effort: high\n',
      );
      File(p.join(botHome.path, 'AGENTS.md')).writeAsStringSync(
        '---\npreferredReasoningEffort: low\n---\nRole\n',
      );
      File(p.join(botHome.path, 'SOUL.md')).writeAsStringSync(
        '---\npreferred_reasoning_effort: minimal\n---\nSoul\n',
      );

      final res1 = const PersonaContextLoader().load(roots);
      expect(res1.ok, isTrue, reason: '${res1.error}');
      expect(
        res1.value!.manifest!.preferredReasoningEffort,
        equals(ReasoningEffort.high),
      );
      expect(
        res1.value!.manifest!.fieldSources['preferredReasoningEffort'],
        equals('profile.yaml'),
      );

      // 2. Explicit "default" in profile.yaml suppresses fallback to AGENTS.md / SOUL.md
      File(p.join(botHome.path, 'profile.yaml')).writeAsStringSync(
        'preferredReasoningEffort: default\n',
      );
      final res2 = const PersonaContextLoader().load(roots);
      expect(res2.ok, isTrue, reason: '${res2.error}');
      expect(res2.value!.manifest!.preferredReasoningEffort, isNull);
      expect(
        res2.value!.manifest!.fieldSources.containsKey('preferredReasoningEffort'),
        isFalse,
      );

      // 3. Fallback to AGENTS.md when profile.yaml omits preferredReasoningEffort
      File(p.join(botHome.path, 'profile.yaml')).writeAsStringSync(
        'displayName: FallbackTest\n',
      );
      final res3 = const PersonaContextLoader().load(roots);
      expect(res3.ok, isTrue, reason: '${res3.error}');
      expect(
        res3.value!.manifest!.preferredReasoningEffort,
        equals(ReasoningEffort.low),
      );
      expect(
        res3.value!.manifest!.fieldSources['preferredReasoningEffort'],
        equals('AGENTS.md'),
      );

      // 4. Fail-Closed on invalid value in lower source (SOUL.md) even if profile.yaml is valid
      File(p.join(botHome.path, 'SOUL.md')).writeAsStringSync(
        '---\npreferred_reasoning_effort: turbo\n---\nSoul\n',
      );
      final resBadToken = const PersonaContextLoader().load(roots);
      expect(resBadToken.ok, isFalse);
      expect(resBadToken.error!.code, equals(SyscallErrorCode.einval));
      expect(resBadToken.error!.reason, equals('INVALID_PERSONA_MANIFEST'));

      // 5. Fail-Closed on non-string YAML type
      File(p.join(botHome.path, 'SOUL.md')).writeAsStringSync(
        '---\npreferredReasoningEffort: 99\n---\nSoul\n',
      );
      final resBadType = const PersonaContextLoader().load(roots);
      expect(resBadType.ok, isFalse);
      expect(resBadType.error!.code, equals(SyscallErrorCode.einval));
      expect(resBadType.error!.reason, equals('INVALID_PERSONA_MANIFEST'));
    });
  });

  group('Two-layer config fallback & exec_policy isolation ([D-803], [D-816])', () {
    test('LlmEnvLoader respects processEnvironment > sessionCwd > agentHomeDir > currentDir and redacts secrets', () {
      final cwdDir = Directory(p.join(tempRoot.path, 'cwd'))..createSync();
      final homeDir = Directory(p.join(tempRoot.path, 'home'))..createSync();
      final procDir = Directory(p.join(tempRoot.path, 'proc'))..createSync();

      Directory(p.join(procDir.path, '.agent_os')).createSync();
      File(p.join(procDir.path, '.agent_os', '.env')).writeAsStringSync('''
OPENROUTER_API_KEY=sk-or-proc-0000000000000001
OPENAI_API_KEY=sk-openai-proc-0000000000001
GEMINI_API_KEY=gemini-proc-secret
NOUS_API_KEY=nous-proc-secret
''');

      Directory(p.join(homeDir.path, '.agent_os')).createSync();
      File(p.join(homeDir.path, '.agent_os', '.env')).writeAsStringSync('''
OPENROUTER_API_KEY=sk-or-home-0000000000000002
OPENAI_API_KEY=sk-openai-home-0000000000002
GEMINI_API_KEY=gemini-home-secret
''');

      Directory(p.join(cwdDir.path, '.agent_os')).createSync();
      File(p.join(cwdDir.path, '.agent_os', '.env')).writeAsStringSync('''
OPENROUTER_API_KEY=sk-or-cwd-0000000000000003
OPENAI_API_KEY=sk-openai-cwd-0000000000003
''');

      final redactor = SecretRedactor();
      final loader = LlmEnvLoader(
        processEnvironment: const <String, String>{
          'OPENROUTER_API_KEY': 'sk-or-env-0000000000000004',
        },
        sessionCwd: cwdDir.path,
        agentHomeDir: homeDir.path,
        currentDirectoryPath: procDir.path,
        redactor: redactor,
      );

      expect(loader.get('OPENROUTER_API_KEY'), equals('sk-or-env-0000000000000004'));
      expect(loader.get('OPENAI_API_KEY'), equals('sk-openai-cwd-0000000000003'));
      expect(loader.get('GEMINI_API_KEY'), equals('gemini-home-secret'));
      expect(loader.get('NOUS_API_KEY'), equals('nous-proc-secret'));

      // All discovered secrets across layers must be redacted.
      expect(
        redactor.redactString('leaked gemini-home-secret and nous-proc-secret'),
        isNot(contains('gemini-home-secret')),
      );
      expect(
        redactor.redactString('leaked gemini-home-secret and nous-proc-secret'),
        isNot(contains('nous-proc-secret')),
      );
    });

    test('ModelsConfigLoader falls back to agentHomeDir and validates maxConcurrentRequests', () {
      final cwdDir = Directory(p.join(tempRoot.path, 'cwd_m'))..createSync();
      final homeDir = Directory(p.join(tempRoot.path, 'home_m'))..createSync();
      Directory(p.join(homeDir.path, '.agent_os')).createSync();
      File(p.join(homeDir.path, '.agent_os', 'models.json')).writeAsStringSync('''
{
  "providers": {
    "local-ollama": { "maxConcurrentRequests": 0 },
    "openai-compat": { "maxConcurrentRequests": -2 },
    "openrouter": { "maxConcurrentRequests": 6 },
    "openai": { "maxConcurrentRequests": "bad" }
  }
}
''');

      final res = ModelsConfigLoader(
        sessionCwd: cwdDir.path,
        agentHomeDir: homeDir.path,
        currentDirectoryPath: tempRoot.path,
      ).load();

      expect(res.loadedFromFile, isTrue);
      expect(res.sourcePath, equals(p.normalize(p.join(homeDir.path, '.agent_os', 'models.json'))));
      expect(res.config.forProvider(LlmProviderId.localOllama).effectiveMaxConcurrentRequests, equals(1));
      expect(res.config.forProvider(LlmProviderId.openaiCompat).effectiveMaxConcurrentRequests, equals(1));
      expect(res.config.forProvider(LlmProviderId.openRouter).effectiveMaxConcurrentRequests, equals(6));
      expect(res.config.forProvider(LlmProviderId.openai).effectiveMaxConcurrentRequests, equals(4));
      expect(
        res.warnings.where((w) => w.contains('INVALID_MAX_CONCURRENT_REQUESTS')).length,
        equals(3),
      );
    });

    test('ExecPolicyConfigLoader NEVER inherits agentHomeDir policy into external repos', () {
      final extRepo = Directory(p.join(tempRoot.path, 'ext_exec'))..createSync();
      final botHome = Directory(p.join(tempRoot.path, 'home_exec'))..createSync();
      Directory(p.join(botHome.path, '.agent_os')).createSync();
      File(p.join(botHome.path, '.agent_os', 'exec_policy.json')).writeAsStringSync('''
{
  "allow": [
    { "command": "pytest" }
  ],
  "allowSubprocessUserApproval": true
}
''');

      // External repo (!isTargetDerivedFromAgentHome) -> MUST NOT inherit botHome exec_policy.json
      final extLoad = ExecPolicyConfigLoader(
        sessionCwd: extRepo.path,
        agentHomeDir: botHome.path,
        isTargetDerivedFromAgentHome: false,
        currentDirectoryPath: botHome.path,
      ).load();
      expect(extLoad.loadedFromFile, isFalse);
      expect(extLoad.config.allow, isEmpty);
      expect(extLoad.config.subprocessApprovalProfiles, isEmpty);

      // Derived workspace (isTargetDerivedFromAgentHome) -> inherits botHome exec_policy.json
      final derivedLoad = ExecPolicyConfigLoader(
        sessionCwd: p.join(botHome.path, '.agent_os', 'ws', 'card_01'),
        agentHomeDir: botHome.path,
        isTargetDerivedFromAgentHome: true,
        currentDirectoryPath: tempRoot.path,
      ).load();
      expect(derivedLoad.loadedFromFile, isTrue);
      expect(derivedLoad.config.rulesForCommand('pytest'), isNotEmpty);
    });
  });
}
