import 'dart:io';

import 'package:agent_wire/agent_wire.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('WorkspaceModeResolver & CliModeOption [D-1601]', () {
    late Directory tempDir;
    late Directory botSoulRepo;
    late Directory botProfileRepo;
    late Directory normalRepo;
    late Directory agentsOnlyRepo;
    late Directory plainDir;
    late Directory plainWithSoulDir;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_wire_mode_resolver_');

      botSoulRepo = Directory(p.join(tempDir.path, 'bot_soul'))..createSync();
      Directory(p.join(botSoulRepo.path, '.jj')).createSync();
      File(p.join(botSoulRepo.path, 'SOUL.md')).writeAsStringSync('# Soul\n');

      botProfileRepo = Directory(p.join(tempDir.path, 'bot_profile'))
        ..createSync();
      Directory(p.join(botProfileRepo.path, '.jj')).createSync();
      File(p.join(botProfileRepo.path, 'profile.yaml'))
          .writeAsStringSync('displayName: Profile Bot\n');

      normalRepo = Directory(p.join(tempDir.path, 'normal_repo'))..createSync();
      Directory(p.join(normalRepo.path, '.jj')).createSync();

      agentsOnlyRepo = Directory(p.join(tempDir.path, 'agents_only'))
        ..createSync();
      Directory(p.join(agentsOnlyRepo.path, '.jj')).createSync();
      File(p.join(agentsOnlyRepo.path, 'AGENTS.md'))
          .writeAsStringSync('# Repo agents\n');

      plainDir = Directory(p.join(tempDir.path, 'plain_dir'))..createSync();

      plainWithSoulDir = Directory(p.join(tempDir.path, 'plain_with_soul'))
        ..createSync();
      File(p.join(plainWithSoulDir.path, 'SOUL.md'))
          .writeAsStringSync('# Not a jj repo\n');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('CliModeOption.parse accepts auto/single/bot and rejects invalid', () {
      expect(CliModeOption.parse(null), equals(CliModeOption.auto));
      expect(CliModeOption.parse('  '), equals(CliModeOption.auto));
      expect(CliModeOption.parse('auto'), equals(CliModeOption.auto));
      expect(CliModeOption.parse('SINGLE'), equals(CliModeOption.single));
      expect(CliModeOption.parse(' Bot '), equals(CliModeOption.bot));
      expect(
        () => CliModeOption.parse('invalid'),
        throwsA(isA<FormatException>()),
      );
    });

    test('isJjRepositoryDirectory and isBotHomeDirectory marker rules', () {
      expect(WorkspaceModeResolver.isJjRepositoryDirectory(''), isFalse);
      expect(WorkspaceModeResolver.isJjRepositoryDirectory(plainDir.path),
          isFalse);
      expect(WorkspaceModeResolver.isJjRepositoryDirectory(normalRepo.path),
          isTrue);

      expect(WorkspaceModeResolver.isBotHomeDirectory(botSoulRepo.path), isTrue);
      expect(
        WorkspaceModeResolver.isBotHomeDirectory(botProfileRepo.path),
        isTrue,
      );
      expect(
        WorkspaceModeResolver.isBotHomeDirectory(agentsOnlyRepo.path),
        isFalse,
      );
      expect(
        WorkspaceModeResolver.isBotHomeDirectory(normalRepo.path),
        isFalse,
      );
      expect(
        WorkspaceModeResolver.isBotHomeDirectory(plainWithSoulDir.path),
        isFalse,
      );
    });

    test('pathsEqual normalizes and respects platform case sensitivity', () {
      final a = p.join(normalRepo.path, '.', 'sub', '..');
      expect(WorkspaceModeResolver.pathsEqual(a, normalRepo.path), isTrue);
      expect(
        WorkspaceModeResolver.pathsEqual(normalRepo.path, botSoulRepo.path),
        isFalse,
      );
      if (Platform.isWindows) {
        expect(
          WorkspaceModeResolver.pathsEqual(
            normalRepo.path.toUpperCase(),
            normalRepo.path.toLowerCase(),
          ),
          isTrue,
        );
      }
    });

    test('normalizePersonaToken strips single leading @ and rejects invalid', () {
      expect(WorkspaceModeResolver.normalizePersonaToken(null), isNull);
      expect(WorkspaceModeResolver.normalizePersonaToken('   '), isNull);
      expect(
        WorkspaceModeResolver.normalizePersonaToken('reviewer'),
        equals('reviewer'),
      );
      expect(
        WorkspaceModeResolver.normalizePersonaToken('@reviewer_01-a'),
        equals('reviewer_01-a'),
      );
      for (final bad in const <String>[
        '@',
        '@@reviewer',
        '../evil',
        'bad/id',
        '-leading-dash',
        '_leading_under',
        'has space',
      ]) {
        expect(
          () => WorkspaceModeResolver.normalizePersonaToken(bad),
          throwsA(isA<FormatException>()),
          reason: 'Expected FormatException for "$bad"',
        );
      }
    });

    test('truth table rows 1-4: invalid --mode and --mode single rules', () {
      // Row 1: invalid --mode
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'unknown',
          currentDirectory: normalRepo.path,
        ),
        throwsA(isA<FormatException>()),
      );

      // Row 2: --mode single + --bot-home
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'single',
          rawBotHome: botSoulRepo.path,
          currentDirectory: normalRepo.path,
        ),
        throwsA(isA<FormatException>()),
      );

      // Row 3: --mode single + --persona
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'single',
          rawPersona: '@reviewer',
          currentDirectory: botSoulRepo.path,
        ),
        throwsA(isA<FormatException>()),
      );

      // Row 4: --mode single suppresses Bot Home auto-detection
      final forcedSingle = WorkspaceModeResolver.resolve(
        rawMode: 'single',
        currentDirectory: botSoulRepo.path,
      );
      expect(forcedSingle.cliMode, equals(ResolvedCliMode.single));
      expect(forcedSingle.isBotMode, isFalse);
      expect(forcedSingle.kernelModeWire, equals('mode_a'));
      expect(forcedSingle.botHome, isNull);
      expect(
        forcedSingle.cwd,
        equals(p.normalize(p.absolute(botSoulRepo.path))),
      );
      expect(forcedSingle.personaId, isNull);
      expect(forcedSingle.autoDetectedBotHome, isFalse);
    });

    test('truth table rows 5-6: explicit --bot-home (mode_b and mode_c)', () {
      for (final mode in const <String>['auto', 'bot']) {
        // Row 5: --bot-home without --cwd -> mode_b
        final modeB = WorkspaceModeResolver.resolve(
          rawMode: mode,
          rawBotHome: botSoulRepo.path,
          rawPersona: '@reviewer',
          currentDirectory: normalRepo.path,
        );
        expect(modeB.cliMode, equals(ResolvedCliMode.bot));
        expect(modeB.kernelModeWire, equals('mode_b'));
        expect(
          modeB.botHome,
          equals(p.normalize(p.absolute(botSoulRepo.path))),
        );
        expect(modeB.cwd, equals(modeB.botHome));
        expect(modeB.personaId, equals('reviewer'));
        expect(modeB.autoDetectedBotHome, isFalse);

        // Row 6a: --bot-home + same --cwd -> mode_b
        final sameCwd = WorkspaceModeResolver.resolve(
          rawMode: mode,
          rawBotHome: botSoulRepo.path,
          rawCwd: botSoulRepo.path,
          currentDirectory: normalRepo.path,
        );
        expect(sameCwd.kernelModeWire, equals('mode_b'));
        expect(sameCwd.autoDetectedBotHome, isFalse);

        // Row 6b: --bot-home + different --cwd -> mode_c
        final modeC = WorkspaceModeResolver.resolve(
          rawMode: mode,
          rawBotHome: botSoulRepo.path,
          rawCwd: normalRepo.path,
          currentDirectory: plainDir.path,
        );
        expect(modeC.cliMode, equals(ResolvedCliMode.bot));
        expect(modeC.kernelModeWire, equals('mode_c'));
        expect(
          modeC.botHome,
          equals(p.normalize(p.absolute(botSoulRepo.path))),
        );
        expect(modeC.cwd, equals(p.normalize(p.absolute(normalRepo.path))));
        expect(modeC.autoDetectedBotHome, isFalse);
      }
    });

    test('truth table rows 7-8: auto-detected Bot Home from fallbackDir or --cwd', () {
      // Row 7a: fallbackDir has SOUL.md, no --cwd -> mode_b, autoDetected=true
      final fromFallbackB = WorkspaceModeResolver.resolve(
        rawMode: 'auto',
        currentDirectory: botSoulRepo.path,
      );
      expect(fromFallbackB.cliMode, equals(ResolvedCliMode.bot));
      expect(fromFallbackB.kernelModeWire, equals('mode_b'));
      expect(
        fromFallbackB.botHome,
        equals(p.normalize(p.absolute(botSoulRepo.path))),
      );
      expect(fromFallbackB.cwd, equals(fromFallbackB.botHome));
      expect(fromFallbackB.autoDetectedBotHome, isTrue);

      // Row 7b: fallbackDir has profile.yaml + external --cwd -> mode_c, autoDetected=true
      final fromFallbackC = WorkspaceModeResolver.resolve(
        rawMode: 'bot',
        rawCwd: normalRepo.path,
        rawPersona: 'implementer',
        currentDirectory: botProfileRepo.path,
      );
      expect(fromFallbackC.cliMode, equals(ResolvedCliMode.bot));
      expect(fromFallbackC.kernelModeWire, equals('mode_c'));
      expect(
        fromFallbackC.botHome,
        equals(p.normalize(p.absolute(botProfileRepo.path))),
      );
      expect(
        fromFallbackC.cwd,
        equals(p.normalize(p.absolute(normalRepo.path))),
      );
      expect(fromFallbackC.personaId, equals('implementer'));
      expect(fromFallbackC.autoDetectedBotHome, isTrue);

      // Row 8: fallbackDir is non-Bot, --cwd is Bot Home -> mode_b, autoDetected=true
      final fromCwd = WorkspaceModeResolver.resolve(
        rawMode: 'auto',
        rawCwd: botSoulRepo.path,
        currentDirectory: normalRepo.path,
      );
      expect(fromCwd.cliMode, equals(ResolvedCliMode.bot));
      expect(fromCwd.kernelModeWire, equals('mode_b'));
      expect(fromCwd.botHome, equals(p.normalize(p.absolute(botSoulRepo.path))));
      expect(fromCwd.cwd, equals(fromCwd.botHome));
      expect(fromCwd.autoDetectedBotHome, isTrue);
    });

    test('truth table rows 9-14: non-Bot errors, mode_a fallback, and invalid paths/persona', () {
      // Row 9: --mode bot without Bot Home -> FormatException
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'bot',
          currentDirectory: agentsOnlyRepo.path,
        ),
        throwsA(isA<FormatException>()),
      );

      // Row 10: --mode auto + --persona without Bot Home -> FormatException
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'auto',
          rawPersona: 'reviewer',
          currentDirectory: normalRepo.path,
        ),
        throwsA(isA<FormatException>()),
      );

      // Row 11: --mode auto in AGENTS.md-only repo -> single (mode_a)
      final singleAgents = WorkspaceModeResolver.resolve(
        rawMode: 'auto',
        currentDirectory: agentsOnlyRepo.path,
      );
      expect(singleAgents.cliMode, equals(ResolvedCliMode.single));
      expect(singleAgents.kernelModeWire, equals('mode_a'));
      expect(singleAgents.botHome, isNull);
      expect(
        singleAgents.cwd,
        equals(p.normalize(p.absolute(agentsOnlyRepo.path))),
      );
      expect(singleAgents.autoDetectedBotHome, isFalse);

      // Row 12: missing or non-.jj --bot-home -> FormatException
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'auto',
          rawBotHome: plainWithSoulDir.path,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'auto',
          rawBotHome: p.join(tempDir.path, 'does_not_exist'),
        ),
        throwsA(isA<FormatException>()),
      );

      // Row 13: missing or non-.jj --cwd -> FormatException
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'auto',
          rawCwd: plainDir.path,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'single',
          rawCwd: plainDir.path,
        ),
        throwsA(isA<FormatException>()),
      );
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'auto',
          rawBotHome: botSoulRepo.path,
          rawCwd: plainDir.path,
        ),
        throwsA(isA<FormatException>()),
      );

      // Row 14: invalid --persona -> FormatException
      expect(
        () => WorkspaceModeResolver.resolve(
          rawMode: 'bot',
          rawBotHome: botSoulRepo.path,
          rawPersona: '../escape',
        ),
        throwsA(isA<FormatException>()),
      );
    });

    test('resolveWorkspacePaths compatibility wrapper matches resolve(auto)', () {
      final res = WorkspaceModeResolver.resolveWorkspacePaths(
        rawCwd: normalRepo.path,
        currentDirectory: botSoulRepo.path,
      );
      expect(res.botHome, equals(p.normalize(p.absolute(botSoulRepo.path))));
      expect(res.cwd, equals(p.normalize(p.absolute(normalRepo.path))));
    });
  });

  group('SharedDaemonLauncher.resolve extraDaemonArgs [D-1601]', () {
    late Directory tempDir;
    late File fakeDaemon;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_wire_launcher_');
      fakeDaemon = File(p.join(tempDir.path, 'fake_daemon.exe'))
        ..writeAsStringSync('stub');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('forwards --kanban-max-steps when specified and omits when null', () {
      final withKanban = SharedDaemonLauncher.resolve(
        explicitDaemonPath: fakeDaemon.path,
        maxSteps: 64,
        extraDaemonArgs: const <String>['--kanban-max-steps', '300'],
        maxSyscalls: 512,
      );
      expect(withKanban, isNotNull);
      expect(
        withKanban!.arguments,
        equals(<String>[
          '--max-steps',
          '64',
          '--max-syscalls',
          '512',
          '--kanban-max-steps',
          '300',
        ]),
      );

      final withoutKanban = SharedDaemonLauncher.resolve(
        explicitDaemonPath: fakeDaemon.path,
        maxSteps: 64,
      );
      expect(withoutKanban, isNotNull);
      expect(
        withoutKanban!.arguments,
        equals(<String>['--max-steps', '64']),
      );
      expect(withoutKanban.arguments, isNot(contains('--kanban-max-steps')));
    });
  });
}
