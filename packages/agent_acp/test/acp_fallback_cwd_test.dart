import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_kernel/agent_kernel.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/acp_test_support.dart';

void main() {
  Directory createJjRepo(String prefix) {
    final dir = createTempTestDir(prefix);
    final initRes = Process.runSync(
      'jj',
      const <String>['--no-pager', 'git', 'init', '--colocate'],
      workingDirectory: dir.path,
      runInShell: false,
      environment: JjDriver.buildNonInteractiveEnvironment(),
    );
    expect(initRes.exitCode, equals(0), reason: '${initRes.stderr}');
    Process.runSync(
      'jj',
      const <String>['--no-pager', 'config', 'set', '--repo', 'user.name', 'Test'],
      workingDirectory: dir.path,
      runInShell: false,
      environment: JjDriver.buildNonInteractiveEnvironment(),
    );
    Process.runSync(
      'jj',
      const <String>[
        '--no-pager',
        'config',
        'set',
        '--repo',
        'user.email',
        'test@example.com',
      ],
      workingDirectory: dir.path,
      runInShell: false,
      environment: JjDriver.buildNonInteractiveEnvironment(),
    );
    return dir;
  }

  group('LlmEnvLoader & ModelsConfigLoader fallbackConfigDir precedence', () {
    test('loads fallbackConfigDir below sessionCwd/agentHomeDir and above currentDirectory',
        () {
      final sessionDir = createTempTestDir('fm_fb_sess_');
      final homeDir = createTempTestDir('fm_fb_home_');
      final fallbackDir = createTempTestDir('fm_fb_cfg_');
      final currentDir = createTempTestDir('fm_fb_cur_');

      Directory(p.join(fallbackDir.path, '.agent_os')).createSync(recursive: true);
      File(p.join(fallbackDir.path, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=from_fallback\nGEMINI_API_KEY=from_fallback_gemini\n',
      );
      File(p.join(fallbackDir.path, '.agent_os', 'models.json')).writeAsStringSync(
        '{"providers":{"openai":{"enable":true,"autoFetch":false,"models":["gpt-fb"]}}}',
      );

      Directory(p.join(currentDir.path, '.agent_os')).createSync(recursive: true);
      File(p.join(currentDir.path, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=from_current\nOPENROUTER_API_KEY=from_current_or\n',
      );
      File(p.join(currentDir.path, '.agent_os', 'models.json')).writeAsStringSync(
        '{"providers":{"openai":{"enable":true,"autoFetch":false,"models":["gpt-cur"]}}}',
      );

      // 1. Without sessionCwd/agentHomeDir files, fallbackConfigDir beats currentDirectory.
      final env1 = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        sessionCwd: sessionDir.path,
        agentHomeDir: homeDir.path,
        fallbackConfigDir: fallbackDir.path,
        currentDirectoryPath: currentDir.path,
      );
      expect(env1.get('OPENAI_API_KEY'), equals('from_fallback'));
      expect(env1.get('GEMINI_API_KEY'), equals('from_fallback_gemini'));
      expect(env1.get('OPENROUTER_API_KEY'), equals('from_current_or'));

      final models1 = ModelsConfigLoader(
        sessionCwd: sessionDir.path,
        agentHomeDir: homeDir.path,
        fallbackConfigDir: fallbackDir.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(
        models1.config.forProvider(LlmProviderId.openai).models,
        equals(<String>['gpt-fb']),
      );

      // 2. agentHomeDir overrides fallbackConfigDir.
      Directory(p.join(homeDir.path, '.agent_os')).createSync(recursive: true);
      File(p.join(homeDir.path, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=from_home\n',
      );
      File(p.join(homeDir.path, '.agent_os', 'models.json')).writeAsStringSync(
        '{"providers":{"openai":{"enable":true,"autoFetch":false,"models":["gpt-home"]}}}',
      );

      final env2 = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        sessionCwd: sessionDir.path,
        agentHomeDir: homeDir.path,
        fallbackConfigDir: fallbackDir.path,
        currentDirectoryPath: currentDir.path,
      );
      expect(env2.get('OPENAI_API_KEY'), equals('from_home'));
      expect(env2.get('GEMINI_API_KEY'), equals('from_fallback_gemini'));

      final models2 = ModelsConfigLoader(
        sessionCwd: sessionDir.path,
        agentHomeDir: homeDir.path,
        fallbackConfigDir: fallbackDir.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(
        models2.config.forProvider(LlmProviderId.openai).models,
        equals(<String>['gpt-home']),
      );

      // 3. sessionCwd overrides both agentHomeDir and fallbackConfigDir.
      Directory(p.join(sessionDir.path, '.agent_os')).createSync(recursive: true);
      File(p.join(sessionDir.path, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=from_session\n',
      );
      File(p.join(sessionDir.path, '.agent_os', 'models.json')).writeAsStringSync(
        '{"providers":{"openai":{"enable":true,"autoFetch":false,"models":["gpt-sess"]}}}',
      );

      final env3 = LlmEnvLoader(
        processEnvironment: const <String, String>{},
        sessionCwd: sessionDir.path,
        agentHomeDir: homeDir.path,
        fallbackConfigDir: fallbackDir.path,
        currentDirectoryPath: currentDir.path,
      );
      expect(env3.get('OPENAI_API_KEY'), equals('from_session'));

      final models3 = ModelsConfigLoader(
        sessionCwd: sessionDir.path,
        agentHomeDir: homeDir.path,
        fallbackConfigDir: fallbackDir.path,
        currentDirectoryPath: currentDir.path,
      ).load();
      expect(
        models3.config.forProvider(LlmProviderId.openai).models,
        equals(<String>['gpt-sess']),
      );
    });
  });

  group('AcpServer --fallback-cwd behavior', () {
    test(
        'falls back on non-jj cwd, preserves normal behavior on jj project, promotes activeWorkspaceCwd, and inherits fallback models.json',
        () async {
      final fallbackRepo = createJjRepo('fm_fb_default_');
      final realProjectRepo = createJjRepo('fm_fb_project_');
      final nonJjAppDir = createTempTestDir('fm_fb_app_dir_');

      // Configure models.json + .env only in fallbackRepo.
      Directory(p.join(fallbackRepo.path, '.agent_os'))
          .createSync(recursive: true);
      File(p.join(fallbackRepo.path, '.agent_os', '.env')).writeAsStringSync(
        'OPENAI_API_KEY=sk-test-fallback-key\n',
      );
      File(p.join(fallbackRepo.path, '.agent_os', 'models.json'))
          .writeAsStringSync('''
{
  "providers": {
    "local-ollama": { "enable": true, "autoFetch": false, "models": ["gemma4:12b"] },
    "openai": { "enable": true, "autoFetch": false, "models": ["gpt-fallback-custom"] },
    "ollama-cloud": { "enable": false, "autoFetch": false },
    "openrouter": { "enable": false, "autoFetch": false },
    "gemini": { "enable": false, "autoFetch": false },
    "nous-portal": { "enable": false, "autoFetch": false },
    "openai-compat": { "enable": false, "autoFetch": false }
  }
}
''');

      final pair = InMemoryAcpStreamPair();
      final serverPeer = JsonRpcPeer(
        input: pair.serverIn,
        output: pair.serverOut,
      );
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          fallbackCwd: fallbackRepo.path,
          services: const <SystemService>[],
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
      );

      // 1. Registration probe with non-jj app directory -> falls back to fallbackRepo.
      final probeRes = await clientPeer.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': nonJjAppDir.path,
          'mcpServers': const <Object>[],
        },
      ) as Map<String, dynamic>;

      expect(probeRes['sessionId'], isA<String>());
      final probeMeta = probeRes['_meta'] as Map<String, dynamic>;
      expect(probeMeta[AcpMetaKeys.fallbackFromCwd], equals(nonJjAppDir.path));
      final probeRoots =
          probeMeta[AcpMetaKeys.executionRoots] as Map<String, dynamic>;
      expect(
        HostPathUtils.pathsEqual(
          probeRoots['targetWorkspaceDir'] as String,
          fallbackRepo.path,
        ),
        isTrue,
      );
      // App directory must NOT be polluted with .agent_os/.
      expect(Directory(p.join(nonJjAppDir.path, '.agent_os')).existsSync(), isFalse);

      // Model catalog reflects fallbackRepo/.agent_os/models.json.
      final probeConfigOptions = probeRes['configOptions'] as List<dynamic>;
      final probeModelOpt = probeConfigOptions
          .cast<Map<String, dynamic>>()
          .firstWhere((opt) => opt['id'] == AcpConfigOptionIds.model);
      final probeModelValues = (probeModelOpt['options'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map((o) => o['value'] as String)
          .toList();
      expect(probeModelValues, contains('openai/gpt-fallback-custom'));

      // 2. Real jj project session in same daemon -> NO fallback, normal behavior,
      //    activeWorkspaceCwd promoted, and fallbackRepo models.json still inherited.
      final projectRes = await clientPeer.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': realProjectRepo.path,
          'mcpServers': const <Object>[],
        },
      ) as Map<String, dynamic>;

      final projectMeta = projectRes['_meta'] as Map<String, dynamic>;
      expect(projectMeta.containsKey(AcpMetaKeys.fallbackFromCwd), isFalse);
      final projectRoots =
          projectMeta[AcpMetaKeys.executionRoots] as Map<String, dynamic>;
      expect(
        HostPathUtils.pathsEqual(
          projectRoots['targetWorkspaceDir'] as String,
          realProjectRepo.path,
        ),
        isTrue,
      );
      expect(
        HostPathUtils.pathsEqual(
          server.activeWorkspaceCwd!,
          realProjectRepo.path,
        ),
        isTrue,
      );

      final projectConfigOptions = projectRes['configOptions'] as List<dynamic>;
      final projectModelOpt = projectConfigOptions
          .cast<Map<String, dynamic>>()
          .firstWhere((opt) => opt['id'] == AcpConfigOptionIds.model);
      final projectModelValues = (projectModelOpt['options'] as List<dynamic>)
          .cast<Map<String, dynamic>>()
          .map((o) => o['value'] as String)
          .toList();
      expect(projectModelValues, contains('openai/gpt-fallback-custom'));
    });

    test('fails closed on corrupted .jj directory instead of silently falling back',
        () async {
      final fallbackRepo = createJjRepo('fm_fb_corrupt_fb_');
      final corruptedDir = createTempTestDir('fm_fb_corrupt_ws_');
      // Create .jj directory without .jj/repo -> JJ_REPO_STORE_NOT_FOUND (not NOT_A_JJ_REPO).
      Directory(p.join(corruptedDir.path, '.jj')).createSync(recursive: true);

      final pair = InMemoryAcpStreamPair();
      final serverPeer = JsonRpcPeer(
        input: pair.serverIn,
        output: pair.serverOut,
      );
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          fallbackCwd: fallbackRepo.path,
          services: const <SystemService>[],
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
      );

      await expectLater(
        clientPeer.sendRequest(
          AcpMethods.sessionNew,
          <String, dynamic>{
            'cwd': corruptedDir.path,
            'mcpServers': const <Object>[],
          },
        ),
        throwsA(
          isA<JsonRpcException>().having(
            (e) => (e.data as Map<String, dynamic>?)?['reason'],
            'reason',
            equals('JJ_REPO_STORE_NOT_FOUND'),
          ),
        ),
      );
    });

    test('supports fallback in Mode B/C with defaultAgentHomeDir', () async {
      final botHomeRepo = createJjRepo('fm_fb_bothome_');
      final nonJjAppDir = createTempTestDir('fm_fb_bothome_app_');
      File(p.join(botHomeRepo.path, 'SOUL.md')).writeAsStringSync('# Soul\n');

      final pair = InMemoryAcpStreamPair();
      final serverPeer = JsonRpcPeer(
        input: pair.serverIn,
        output: pair.serverOut,
      );
      final server = AcpServer(
        peer: serverPeer,
        config: AcpServerConfig(
          defaultAgentHomeDir: botHomeRepo.path,
          fallbackCwd: botHomeRepo.path,
          services: const <SystemService>[],
        ),
      );
      addTearDown(() async {
        await server.dispose();
        await pair.close();
      });

      final clientPeer = JsonRpcPeer(
        input: pair.clientIn,
        output: pair.clientOut,
      );

      final res = await clientPeer.sendRequest(
        AcpMethods.sessionNew,
        <String, dynamic>{
          'cwd': nonJjAppDir.path,
          'mcpServers': const <Object>[],
        },
      ) as Map<String, dynamic>;

      final meta = res['_meta'] as Map<String, dynamic>;
      expect(meta[AcpMetaKeys.fallbackFromCwd], equals(nonJjAppDir.path));
      final roots = meta[AcpMetaKeys.executionRoots] as Map<String, dynamic>;
      expect(
        HostPathUtils.pathsEqual(
          roots['targetWorkspaceDir'] as String,
          botHomeRepo.path,
        ),
        isTrue,
      );
      expect(
        HostPathUtils.pathsEqual(
          roots['agentHomeDir'] as String,
          botHomeRepo.path,
        ),
        isTrue,
      );
    });
  });

  group('agent_os_daemon CLI --fallback-cwd validation', () {
    test('exits with code 64 when --fallback-cwd is not a jj repository', () {
      final nonJjDir = createTempTestDir('fm_fb_cli_nojj_');
      final directDaemon = File(p.join('bin', 'agent_os_daemon.dart'));
      final daemonPath = directDaemon.existsSync()
          ? directDaemon.path
          : p.join('packages', 'agent_acp', 'bin', 'agent_os_daemon.dart');
      final res = Process.runSync(
        Platform.resolvedExecutable,
        <String>[
          'run',
          daemonPath,
          '--fallback-cwd',
          nonJjDir.path,
        ],
        workingDirectory: Directory.current.path,
        runInShell: false,
      );
      expect(res.exitCode, equals(64));
      expect(res.stderr as String, contains('Invalid --fallback-cwd'));
      expect((res.stdout as String).trim(), isEmpty);
    });
  });
}
