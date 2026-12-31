import 'dart:io';

import 'package:agent_workbench/agent_workbench.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  group('KanbanCliRunner service profile forwarding & validation [D-2601]', () {
    late Directory tempDir;
    late Directory repoDir;
    late File dummyDaemonFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_kanban_profile_fwd_');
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

    test('buildArgParser registers all 4 profile flags with expected defaults', () {
      final parser = KanbanCliRunner.buildArgParser();
      final defaultParsed = parser.parse(const <String>[]);
      expect(defaultParsed.option('profile'), equals('full'));
      expect(defaultParsed.multiOption('enable-service'), isEmpty);
      expect(defaultParsed.multiOption('disable-service'), isEmpty);
      expect(defaultParsed.flag('no-kanban'), isFalse);

      final parsed = parser.parse(<String>[
        '--profile',
        'coding',
        '--enable-service',
        'growth',
        '--enable-service',
        'conference',
        '--enable-service',
        'mcp_hub',
        '--enable-service',
        'decision',
        '--enable-service',
        'tool_assist',
        '--enable-service',
        'auto_approval',
        '--enable-service',
        'verification',
        '--disable-service',
        'observer',
        '--disable-service',
        'mcp_hub',
        '--disable-service',
        'decision',
        '--disable-service',
        'tool_assist',
        '--disable-service',
        'auto_approval',
        '--disable-service',
        'verification',
        '--no-kanban',
      ]);
      expect(parsed.option('profile'), equals('coding'));
      expect(
        parsed.multiOption('enable-service'),
        equals(<String>[
          'growth',
          'conference',
          'mcp_hub',
          'decision',
          'tool_assist',
          'auto_approval',
          'verification',
        ]),
      );
      expect(
        parsed.multiOption('disable-service'),
        equals(<String>[
          'observer',
          'mcp_hub',
          'decision',
          'tool_assist',
          'auto_approval',
          'verification',
        ]),
      );
      expect(parsed.flag('no-kanban'), isTrue);
    });

    test('extractAndValidateProfileArgs preserves left-to-right order, = forms, and stops at --', () {
      final extracted = KanbanCliRunner.extractAndValidateProfileArgs(<String>[
        '--port',
        '0',
        '--profile=coding',
        '--disable-service',
        'observer',
        '--no-kanban',
        '--enable-service=kanban',
        '--profile',
        'core',
        '--enable-service',
        'shared_board',
        '--disable-service=growth',
        '--enable-service',
        'conference',
        '--disable-service=conference',
        '--enable-service',
        'mcp_hub',
        '--disable-service=mcp_hub',
        '--enable-service',
        'decision',
        '--disable-service=decision',
        '--enable-service',
        'tool_assist',
        '--disable-service=tool_assist',
        '--enable-service',
        'auto_approval',
        '--disable-service=auto_approval',
        '--enable-service',
        'verification',
        '--disable-service=verification',
        '--',
        '--profile',
        'bogus',
        '--enable-service',
        'unknown_svc',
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
          'shared_board',
          '--disable-service=growth',
          '--enable-service',
          'conference',
          '--disable-service=conference',
          '--enable-service',
          'mcp_hub',
          '--disable-service=mcp_hub',
          '--enable-service',
          'decision',
          '--disable-service=decision',
          '--enable-service',
          'tool_assist',
          '--disable-service=tool_assist',
          '--enable-service',
          'auto_approval',
          '--disable-service=auto_approval',
          '--enable-service',
          'verification',
          '--disable-service=verification',
        ]),
      );
    });

    test('extractAndValidateProfileArgs throws FormatException on invalid inputs', () {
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
        <String>['--disable-service=unknown_svc'],
        <String>['--disable-service='],
        <String>['--disable-service'],
      ];

      for (final badArgs in invalidCases) {
        expect(
          () => KanbanCliRunner.extractAndValidateProfileArgs(badArgs),
          throwsA(isA<FormatException>()),
          reason: 'Expected FormatException for args: $badArgs',
        );
      }
    });

    test('resolveDaemonLaunch forwards profileArgs in order via extraDaemonArgs', () {
      final spec = KanbanCliRunner.resolveDaemonLaunch(
        explicitDaemonPath: dummyDaemonFile.path,
        kanbanMaxSteps: 250,
        profileArgs: const <String>[
          '--profile=coding',
          '--no-kanban',
          '--enable-service',
          'kanban',
          '--disable-service',
          'mcp_hub',
          '--disable-service',
          'decision',
        ],
      );
      expect(spec, isNotNull);
      expect(
        spec!.arguments,
        containsAllInOrder(<String>[
          '--kanban-max-steps',
          '250',
          '--profile=coding',
          '--no-kanban',
          '--enable-service',
          'kanban',
          '--disable-service',
          'mcp_hub',
          '--disable-service',
          'decision',
        ]),
      );
    });

    test('run() forwards ordered profile flags to child daemon launch spec', () async {
      KanbanDaemonLaunchSpec? captured;
      final out = StringBuffer();
      final err = StringBuffer();
      final runner = KanbanCliRunner(
        out: out,
        err: err,
        daemonLaunchOverride: (resolved) {
          captured = resolved;
          return KanbanDaemonLaunchSpec(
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
        '--no-open-browser',
        '--profile=core',
        '--enable-service',
        'kanban',
        '--no-kanban',
        '--enable-service=shared_board',
        '--disable-service',
        'growth',
        '--disable-service=conference',
        '--enable-service',
        'mcp_hub',
        '--disable-service=mcp_hub',
        '--enable-service',
        'decision',
        '--disable-service=decision',
        '--',
        '--profile',
        'bogus',
        '--enable-service',
        'observer',
      ]);

      // Non-existent override executable fails at spawn with exit 1.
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
          '--enable-service=shared_board',
          '--disable-service',
          'growth',
          '--disable-service=conference',
          '--enable-service',
          'mcp_hub',
          '--disable-service=mcp_hub',
          '--enable-service',
          'decision',
          '--disable-service=decision',
        ]),
      );
      expect(forwarded, isNot(contains('bogus')));
      expect(forwarded, isNot(contains('observer')));
    });

    test('run() exits with 64 on invalid profile, unknown service ID, empty value, or missing value', () async {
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
        final runner = KanbanCliRunner(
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

    test('run() evaluates --help before profile validation and documents profile flags', () async {
      final out = StringBuffer();
      final err = StringBuffer();
      final code = await KanbanCliRunner(out: out, err: err)
          .run(<String>['--profile', 'bogus', '--help']);
      expect(code, equals(0));
      expect(err.toString(), isEmpty);
      expect(out.toString(), contains('--profile'));
      expect(out.toString(), contains('--enable-service'));
      expect(out.toString(), contains('--disable-service'));
      expect(out.toString(), contains('--no-kanban'));
      expect(out.toString(), contains('conference'));
      expect(out.toString(), contains('mcp_hub'));
      expect(out.toString(), contains('decision'));
      expect(out.toString(), contains('tool_assist'));
      expect(out.toString(), contains('auto_approval'));
      expect(out.toString(), contains('verification'));
      expect(out.toString(), contains('full (all 10)'));
      expect(
        out.toString(),
        contains(
          'coding (8: kanban+shared_board+observer+mcp_hub+decision+tool_assist+auto_approval+verification, no growth/conference)',
        ),
      );
      expect(
        out.toString(),
        contains(
          '(kanban, shared_board, observer, growth, conference, mcp_hub, decision, tool_assist, auto_approval, verification)',
        ),
      );
      expect(
        out.toString(),
        contains('interactive | decision | allow_once | allow_always | reject_once'),
      );
    });
  });

  group('KanbanCliRunner --provider-url validation & forwarding [D-3203]', () {
    late Directory tempDir;
    late Directory repoDir;
    late File dummyDaemonFile;

    setUp(() {
      tempDir = Directory.systemTemp.createTempSync('fm_kanban_provider_url_');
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

    test('buildArgParser accepts repeatable --provider-url without comma splitting', () {
      final parser = KanbanCliRunner.buildArgParser();
      final parsed = parser.parse(<String>[
        '--provider-url',
        'my-vllm=http://127.0.0.1:8001/v1?tags=a,b',
        '--provider-url',
        'local-ollama=http://127.0.0.1:11435',
      ]);
      expect(
        parsed.multiOption('provider-url'),
        equals(<String>[
          'my-vllm=http://127.0.0.1:8001/v1?tags=a,b',
          'local-ollama=http://127.0.0.1:11435',
        ]),
      );
    });

    test('resolveDaemonLaunch forwards repeatable providerUrls to SharedDaemonLauncher', () {
      final spec = KanbanCliRunner.resolveDaemonLaunch(
        explicitDaemonPath: dummyDaemonFile.path,
        providerUrls: const <String>[
          'my-vllm=http://127.0.0.1:8001/v1',
          'remote-gw=https://gw.example/v1',
        ],
      );
      expect(spec, isNotNull);
      expect(
        spec!.arguments,
        containsAllInOrder(<String>[
          '--provider-url',
          'my-vllm=http://127.0.0.1:8001/v1',
          '--provider-url',
          'remote-gw=https://gw.example/v1',
        ]),
      );
    });

    test('run() forwards valid repeatable --provider-url to child daemon launch spec', () async {
      KanbanDaemonLaunchSpec? captured;
      final out = StringBuffer();
      final err = StringBuffer();
      final runner = KanbanCliRunner(
        out: out,
        err: err,
        daemonLaunchOverride: (resolved) {
          captured = resolved;
          return KanbanDaemonLaunchSpec(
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
        '--no-open-browser',
        '--provider-url',
        'my-vllm=http://127.0.0.1:8001/v1',
        '--provider-url',
        'local-ollama=http://127.0.0.1:11435',
      ]);

      // Non-existent override executable fails at spawn with exit 1 after forwarding.
      expect(exitCode, equals(1));
      expect(captured, isNotNull);
      expect(
        captured!.arguments,
        containsAllInOrder(<String>[
          '--provider-url',
          'my-vllm=http://127.0.0.1:8001/v1',
          '--provider-url',
          'local-ollama=http://127.0.0.1:11435',
        ]),
      );
    });

    test('run() exits with 64 on malformed --provider-url values', () async {
      final invalidSpecs = <String>[
        'missing-equals',
        '=http://127.0.0.1:8000/v1',
        'UPPER_ID=http://127.0.0.1:8000/v1',
        'my-vllm=',
        'my-vllm=   ',
      ];

      for (final badSpec in invalidSpecs) {
        var overrideCalled = false;
        final out = StringBuffer();
        final err = StringBuffer();
        final runner = KanbanCliRunner(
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
          '--provider-url',
          badSpec,
        ]);
        expect(
          code,
          equals(64),
          reason: 'Expected exit 64 for --provider-url "$badSpec"',
        );
        expect(
          err.toString(),
          contains('Argument error:'),
          reason: 'Expected Argument error for --provider-url "$badSpec"',
        );
        expect(overrideCalled, isFalse);
      }
    });
  });
}
