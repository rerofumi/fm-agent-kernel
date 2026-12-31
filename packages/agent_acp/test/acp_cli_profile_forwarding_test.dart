import 'dart:io';

import 'package:agent_acp/agent_acp.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('AcpCliRunner service profile forwarding & Usage sync [D-2601]', () {
    late Directory tempDir;
    late Directory repoDir;
    late File dummyDaemonFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_acp_profile_fwd_');
      repoDir = Directory(p.join(tempDir.path, 'repo'))..createSync();
      Directory(p.join(repoDir.path, '.jj')).createSync();
      dummyDaemonFile = File(p.join(tempDir.path, 'dummy_daemon.exe'))
        ..writeAsStringSync('stub');
    });

    tearDown(() {
      if (tempDir.existsSync()) {
        tempDir.deleteSync(recursive: true);
      }
    });

    test('buildArgParser registers all 4 profile flags without duplicates', () {
      final parser = AcpCliRunner.buildArgParser();
      final parsed = parser.parse(<String>[
        '--profile',
        'coding',
        '--enable-service',
        'growth',
        '--disable-service',
        'observer',
        '--no-kanban',
      ]);
      expect(parsed.option('profile'), equals('coding'));
      expect(parsed.multiOption('enable-service'), equals(<String>['growth']));
      expect(
        parsed.multiOption('disable-service'),
        equals(<String>['observer']),
      );
      expect(parsed.flag('no-kanban'), isTrue);
    });

    test('extractProfileArgs preserves left-to-right order, = forms, and stops at --', () {
      final extracted = AcpCliRunner.extractProfileArgs(<String>[
        '--model',
        'local-ollama/test',
        '--profile=coding',
        '--disable-service',
        'observer',
        '--no-kanban',
        '--enable-service=kanban',
        '--profile',
        'core',
        '--enable-service',
        'growth',
        '--',
        '--profile',
        'full',
        '--disable-service',
        'growth',
        '--no-kanban',
      ]);

      expect(
        extracted,
        equals(<String>[
          '--profile=coding',
          '--disable-service',
          'observer',
          '--no-kanban',
          '--enable-service=kanban',
          '--profile',
          'core',
          '--enable-service',
          'growth',
        ]),
      );
    });

    test('resolveDaemonLaunch maintains noKanban backward compatibility without duplication', () {
      final legacy = AcpCliRunner.resolveDaemonLaunch(
        explicitDaemonPath: dummyDaemonFile.path,
        noKanban: true,
      );
      expect(legacy, isNotNull);
      expect(
        legacy!.arguments.where((a) => a == '--no-kanban').length,
        equals(1),
      );

      final withProfileArgs = AcpCliRunner.resolveDaemonLaunch(
        explicitDaemonPath: dummyDaemonFile.path,
        profileArgs: const <String>[
          '--profile',
          'full',
          '--no-kanban',
          '--enable-service',
          'kanban',
        ],
        noKanban: true,
      );
      expect(withProfileArgs, isNotNull);
      expect(
        withProfileArgs!.arguments.where((a) => a == '--no-kanban').length,
        equals(1),
      );
      expect(
        withProfileArgs.arguments,
        containsAllInOrder(<String>[
          '--profile',
          'full',
          '--no-kanban',
          '--enable-service',
          'kanban',
        ]),
      );
    });

    test('run() forwards ordered profile flags to child daemon and preserves last-write-wins', () async {
      DaemonLaunchSpec? captured;
      final out = StringBuffer();
      final err = StringBuffer();
      final runner = AcpCliRunner(
        out: out,
        err: err,
        daemonLaunchOverride: (resolved) {
          captured = resolved;
          return DaemonLaunchSpec(
            executable: p.join(tempDir.path, 'nonexistent_daemon_binary.exe'),
            arguments: resolved.arguments,
          );
        },
      );

      final exitCode = await runner.run(<String>[
        '--cwd',
        repoDir.path,
        '--daemon',
        dummyDaemonFile.path,
        '--profile=core',
        '--enable-service',
        'kanban',
        '--no-kanban',
        '--enable-service=kanban',
        '--enable-service',
        'growth',
        '--disable-service=growth',
        '--enable-service',
        'conference',
        '--enable-service',
        'decision',
        '--',
        '--profile',
        'bogus',
        '--enable-service',
        'observer',
      ]);

      // Non-existent override executable fails at Process.start with exit 1.
      expect(exitCode, equals(1));
      expect(captured, isNotNull);
      final forwarded = captured!.arguments;
      expect(
        forwarded,
        containsAllInOrder(<String>[
          '--profile=core',
          '--enable-service',
          'kanban',
          '--no-kanban',
          '--enable-service=kanban',
          '--enable-service',
          'growth',
          '--disable-service=growth',
          '--enable-service',
          'conference',
          '--enable-service',
          'decision',
        ]),
      );
      expect(forwarded, isNot(contains('bogus')));
      expect(forwarded, isNot(contains('observer')));
      expect(forwarded.where((a) => a == '--no-kanban').length, equals(1));

      // Verify daemon-side ServiceProfileResolver resolves the forwarded args as expected.
      final daemonResolved = ServiceProfileResolver.resolveFromArgs(forwarded);
      expect(daemonResolved.profile, equals(ServiceProfile.core));
      expect(
        daemonResolved.enabledServiceIds,
        equals(<String>['conference', 'decision', 'kanban']),
      );
    });

    test('run() exits with 64 on invalid profile, invalid service ID, empty value, or missing value', () async {
      final invalidCases = <List<String>>[
        <String>['--profile', 'enterprise'],
        <String>['--profile=enterprise'],
        <String>['--profile='],
        <String>['--profile'],
        <String>['--enable-service', 'unknown_svc'],
        <String>['--enable-service=unknown_svc'],
        <String>['--enable-service='],
        <String>['--enable-service'],
        <String>['--disable-service', 'unknown_svc'],
        <String>['--disable-service='],
        <String>['--disable-service'],
      ];

      for (final badArgs in invalidCases) {
        var overrideCalled = false;
        final out = StringBuffer();
        final err = StringBuffer();
        final runner = AcpCliRunner(
          out: out,
          err: err,
          daemonLaunchOverride: (resolved) {
            overrideCalled = true;
            return resolved;
          },
        );
        final code = await runner.run(<String>[
          '--cwd',
          repoDir.path,
          '--daemon',
          dummyDaemonFile.path,
          ...badArgs,
        ]);
        expect(
          code,
          equals(64),
          reason: 'Expected exit 64 for args: $badArgs (stderr: $err)',
        );
        expect(
          err.toString(),
          contains('Argument error:'),
          reason: 'Expected Argument error for args: $badArgs',
        );
        expect(overrideCalled, isFalse);
      }
    });

    test('run() evaluates --help before profile validation and syncs context inspect Usage', () async {
      // 1. --help with invalid --profile still prints help and returns 0 (RV-003).
      final helpOut = StringBuffer();
      final helpErr = StringBuffer();
      final helpCode = await AcpCliRunner(out: helpOut, err: helpErr)
          .run(<String>['--profile', 'bogus', '--help']);
      expect(helpCode, equals(0));
      expect(helpErr.toString(), isEmpty);

      // 2. ContextInspectSubcommand --help usage line.
      final inspectOut = StringBuffer();
      final inspectErr = StringBuffer();
      final inspectCode = await AcpCliRunner(out: inspectOut, err: inspectErr)
          .run(<String>['context', 'inspect', '--help']);
      expect(inspectCode, equals(0));
      final expectedUsageLine = inspectOut.toString().split('\n').first.trim();
      expect(
        expectedUsageLine,
        contains(
          '[--profile full|coding|core] [--enable-service <id>] [--disable-service <id>] [--no-kanban]',
        ),
      );

      // 3. `acp_cli_client --help` subcommand line matches ContextInspectSubcommand.
      final expectedSubcommandSignature = expectedUsageLine.replaceFirst(
        'Usage: acp_cli_client ',
        '',
      );
      expect(helpOut.toString(), contains('  $expectedSubcommandSignature'));
      expect(helpOut.toString(), contains('--profile'));
      expect(helpOut.toString(), contains('--enable-service'));
      expect(helpOut.toString(), contains('--disable-service'));
      expect(helpOut.toString(), contains('--no-kanban'));
      expect(helpOut.toString(), contains('conference'));
      expect(helpOut.toString(), contains('mcp_hub'));
      expect(helpOut.toString(), contains('decision'));
      expect(helpOut.toString(), contains('tool_assist'));
      expect(helpOut.toString(), contains('auto_approval'));
      expect(helpOut.toString(), contains('verification'));
      expect(helpOut.toString(), contains('all 10'));

      // 4. `acp_cli_client context` (missing subcommand) Usage line matches ContextInspectSubcommand.
      final ctxOut = StringBuffer();
      final ctxErr = StringBuffer();
      final ctxCode = await AcpCliRunner(out: ctxOut, err: ctxErr)
          .run(<String>['context']);
      expect(ctxCode, equals(64));
      expect(ctxErr.toString().trim(), equals(expectedUsageLine));
    });
  });
}
