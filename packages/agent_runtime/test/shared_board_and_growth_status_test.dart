import 'dart:io';

import 'package:agent_drivers/agent_drivers.dart';
import 'package:agent_runtime/agent_runtime.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support/runtime_test_support.dart';

void _runJjSync(String dirPath, List<String> args) {
  final res = Process.runSync(
    'jj',
    <String>['--no-pager', ...args],
    workingDirectory: dirPath,
    runInShell: false,
    environment: JjDriver.buildNonInteractiveEnvironment(),
  );
  if (res.exitCode != 0) {
    throw StateError(
      'jj ${args.join(' ')} failed in $dirPath (${res.exitCode}): ${res.stderr}',
    );
  }
}

void _initJjRepo(String dirPath, {String initialFile = 'README.md'}) {
  Directory(dirPath).createSync(recursive: true);
  _runJjSync(dirPath, const <String>['git', 'init', '--colocate', '.']);
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.name', 'WP2 Test'],
  );
  _runJjSync(
    dirPath,
    const <String>['config', 'set', '--repo', 'user.email', 'wp2@example.com'],
  );
  File(p.join(dirPath, initialFile)).writeAsStringSync('# Initial\n');
  _runJjSync(dirPath, const <String>['commit', '-m', 'initial commit']);
}

void _initBotHome(String botHomePath) {
  _initJjRepo(botHomePath, initialFile: 'WORKSPACE.md');
  File(p.join(botHomePath, 'WORKSPACE.md')).writeAsStringSync('# Workspace\n');
  File(p.join(botHomePath, 'SOUL.md')).writeAsStringSync('# Soul\nRoot bot.\n');
  File(p.join(botHomePath, 'AGENTS.md')).writeAsStringSync('# Agents\nLead\n');
  File(p.join(botHomePath, 'MEMORY.md')).writeAsStringSync('# Memory\n');
  File(p.join(botHomePath, 'profile.yaml')).writeAsStringSync(
    'display_name: "Lead Bot"\nicon: "preset:lead"\n',
  );

  for (final name in <String>['architect', 'implementer', 'reviewer']) {
    final dir = Directory(p.join(botHomePath, 'profiles', name))
      ..createSync(recursive: true);
    File(p.join(dir.path, 'SOUL.md')).writeAsStringSync('# Soul\n$name\n');
    File(p.join(dir.path, 'AGENTS.md')).writeAsStringSync('# Agents\n$name\n');
    File(p.join(dir.path, 'profile.yaml')).writeAsStringSync(
      'display_name: "$name"\nicon: "preset:$name"\n',
    );
  }
  _runJjSync(
    botHomePath,
    const <String>['commit', '-m', '[genesis:default] init'],
  );
}

void main() {
  // SharedBoardCoordinator & shared_board_* tests moved to packages/agent_shared_board/test/ ([D-2301]).
  // BackgroundJobScheduler.inspectGrowthStatus tests moved to packages/agent_growth/test/ ([D-2507]).

  group('WP-2 [D-1405] PersonaInspectionService icon', () {
    late Directory tempRoot;
    late String botHome;

    setUp(() {
      tempRoot = Directory.systemTemp.createTempSync('wp2_growth_persona_test_');
      botHome = p.join(tempRoot.path, 'bot_home');
      _initBotHome(botHome);
    });

    tearDown(() async {
      await safeDeleteDir(tempRoot);
    });

    test('PersonaInspectionService outputs icon in listPersonas and inspectPersona', () async {
      const service = PersonaInspectionService();
      final listed = service.listPersonas(agentHomeDir: botHome);
      final personas =
          (listed['personas'] as List<dynamic>).cast<Map<String, dynamic>>();
      final lead = personas.firstWhere((e) => e['personaId'] == 'default');
      final arch = personas.firstWhere((e) => e['personaId'] == 'architect');
      expect(lead['icon'], 'preset:lead');
      expect(arch['icon'], 'preset:architect');

      final inspected = await service.inspectPersona(
        agentHomeDir: botHome,
        personaId: 'architect',
      );
      expect(inspected.ok, isTrue);
      expect(inspected.value!['icon'], 'preset:architect');
    });
  });
}
