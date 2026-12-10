import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/driver_test_support.dart';

void main() {
  late Directory tempRoot;

  setUp(() {
    tempRoot = Directory.systemTemp.createTempSync('fm_wp1_ws_parent_cfg_');
  });

  tearDown(() => safeDeleteDir(tempRoot));

  group('HostPathUtils.inferMainRepositoryRoot ([D-1502])', () {
    test('extracts main repo root from isolated .agent_os/ws/<wsName> paths and preserves plain paths', () {
      final repoRoot = p.normalize(p.absolute(p.join(tempRoot.path, 'target_repo')));
      final cardWs = p.join(repoRoot, '.agent_os', 'ws', 'card_01');
      final nestedInsideWs = p.join(cardWs, 'lib', 'src');
      final exactWsDir = p.join(repoRoot, '.agent_os', 'ws');

      expect(
        HostPathUtils.pathsEqual(
          HostPathUtils.inferMainRepositoryRoot(cardWs),
          repoRoot,
        ),
        isTrue,
      );
      expect(
        HostPathUtils.pathsEqual(
          HostPathUtils.inferMainRepositoryRoot(nestedInsideWs),
          repoRoot,
        ),
        isTrue,
      );
      expect(
        HostPathUtils.pathsEqual(
          HostPathUtils.inferMainRepositoryRoot(exactWsDir),
          repoRoot,
        ),
        isTrue,
      );
      expect(
        HostPathUtils.pathsEqual(
          HostPathUtils.inferMainRepositoryRoot(repoRoot),
          repoRoot,
        ),
        isTrue,
      );
      expect(HostPathUtils.inferMainRepositoryRoot('   '), isEmpty);
    });
  });

  group('Isolated workspace parent repo .env & models.json resolution ([D-1502])', () {
    test('LlmEnvLoader resolves parent <repo>/.agent_os/.env ahead of agentHomeDir and currentDir', () {
      final repoRoot = Directory(p.join(tempRoot.path, 'repo_a'))..createSync();
      final cardWs = Directory(p.join(repoRoot.path, '.agent_os', 'ws', 'card_01'))
        ..createSync(recursive: true);
      final botHome = Directory(p.join(tempRoot.path, 'bot_home'))..createSync();
      final currentDir = Directory(p.join(tempRoot.path, 'proc_cwd'))..createSync();

      // Parent repo .env (should win over botHome and currentDir for cardWs)
      File(p.join(repoRoot.path, '.agent_os', '.env')).writeAsStringSync('''
OPENAI_API_KEY=sk-openai-parent-repo-secret
GEMINI_API_KEY=gemini-parent-repo-secret
''');

      // Bot home .env
      Directory(p.join(botHome.path, '.agent_os')).createSync(recursive: true);
      File(p.join(botHome.path, '.agent_os', '.env')).writeAsStringSync('''
OPENAI_API_KEY=sk-openai-bot-home-secret
OPENROUTER_API_KEY=sk-or-bot-home-secret
''');

      // Current dir .env
      Directory(p.join(currentDir.path, '.agent_os')).createSync(recursive: true);
      File(p.join(currentDir.path, '.agent_os', '.env')).writeAsStringSync('''
NOUS_API_KEY=nous-current-dir-secret
''');

      final redactor = SecretRedactor();
      final loader = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        sessionCwd: cardWs.path,
        agentHomeDir: botHome.path,
        currentDirectoryPath: currentDir.path,
        redactor: redactor,
      );

      expect(loader.get('OPENAI_API_KEY'), equals('sk-openai-parent-repo-secret'));
      expect(loader.get('GEMINI_API_KEY'), equals('gemini-parent-repo-secret'));
      expect(loader.get('OPENROUTER_API_KEY'), equals('sk-or-bot-home-secret'));
      expect(loader.get('NOUS_API_KEY'), equals('nous-current-dir-secret'));
      expect(
        redactor.redactString('leak sk-openai-parent-repo-secret'),
        isNot(contains('sk-openai-parent-repo-secret')),
      );

      // If cardWs itself has a local .agent_os/.env, sessionCwd still beats parent repo.
      Directory(p.join(cardWs.path, '.agent_os')).createSync(recursive: true);
      File(p.join(cardWs.path, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=sk-openai-card-ws-override\n',
      );
      final loaderWithWsOverride = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        sessionCwd: cardWs.path,
        agentHomeDir: botHome.path,
        currentDirectoryPath: currentDir.path,
      );
      expect(
        loaderWithWsOverride.get('OPENAI_API_KEY'),
        equals('sk-openai-card-ws-override'),
      );
      expect(
        loaderWithWsOverride.get('GEMINI_API_KEY'),
        equals('gemini-parent-repo-secret'),
      );
    });

    test('ModelsConfigLoader and ModelPolicy resolve parent <repo>/.agent_os/{models.json,.env} from isolated ws', () {
      final repoRoot = Directory(p.join(tempRoot.path, 'repo_b'))..createSync();
      final cardWs = Directory(p.join(repoRoot.path, '.agent_os', 'ws', 'ws-card-02'))
        ..createSync(recursive: true);
      final botHome = Directory(p.join(tempRoot.path, 'bot_home_b'))..createSync();
      final currentDir = Directory(p.join(tempRoot.path, 'proc_cwd_b'))..createSync();

      File(p.join(repoRoot.path, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=sk-openai-parent-b-secret\n',
      );
      File(p.join(repoRoot.path, '.agent_os', 'models.json')).writeAsStringSync('''
{
  "providers": {
    "openai": {
      "enable": true,
      "autoFetch": false,
      "models": ["gpt-5.4"]
    }
  }
}
''');

      // Bot home disables openai to prove parent repo takes precedence over botHome.
      Directory(p.join(botHome.path, '.agent_os')).createSync(recursive: true);
      File(p.join(botHome.path, '.agent_os', 'models.json')).writeAsStringSync('''
{
  "providers": {
    "openai": { "enable": false }
  }
}
''');

      final modelsRes = ModelsConfigLoader(
        sessionCwd: cardWs.path,
        agentHomeDir: botHome.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(modelsRes.loadedFromFile, isTrue);
      expect(
        HostPathUtils.pathsEqual(
          modelsRes.sourcePath!,
          p.join(repoRoot.path, '.agent_os', 'models.json'),
        ),
        isTrue,
      );

      final envLoader = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        sessionCwd: cardWs.path,
        agentHomeDir: botHome.path,
        currentDirectoryPath: currentDir.path,
      );
      final policy = ModelPolicy(
        config: modelsRes.config,
        envLoader: envLoader,
      );

      expect(policy.isProviderEnabled(LlmProviderId.openai), isTrue);
      expect(
        policy.validateModel(ModelIdentifier.parse('openai/gpt-5.4').value!),
        isNull,
      );
      expect(
        policy.validateModel(ModelIdentifier.parse('openai/gpt-4o-mini').value!)?.reason,
        equals('MODEL_NOT_ALLOWED'),
      );
    });
  });
}
